defmodule Khenes.Push do
  @moduledoc """
  Reaching people whose phone is in their pocket. A browser that agreed to it is
  a `Khenes.Push.Subscription`; a message goes to all of someone's browsers, and
  the service worker (`priv/static/sw.js`) shows it.

  A message is a map with string keys, sent as it is:

    * `"title"` and `"body"`; `{when}` in either becomes the time in `"at"`, on
      the receiver's own clock
    * `"path"`: where pressing it leads
    * `"tag"`: a later message with the same tag takes its place
    * `"action"`: the words on its button, if it has one

  Members choose what may reach them (`kinds/0`). What someone asked for
  themselves, a reminder, always does. The keys come from the server's own
  secret, see `Khenes.Push.Crypto.key_pair/1`.
  """

  import Ecto.Query

  alias Khenes.Accounts.User
  alias Khenes.Gatherings.Reminder
  alias Khenes.Push.{Crypto, Subscription}
  alias Khenes.Repo
  alias Khenes.Workers.SendPush

  @kinds ~w(live planned replies reactions)
  @batch 100
  # Someone with more browsers than this has mostly old ones.
  @most_browsers 10

  @doc "What a member can switch on and off."
  def kinds, do: @kinds

  # ── Who can be reached ────────────────────────────────────────────────

  @doc """
  Remembers a browser. It belongs to whoever is signed in there now, `nil` for a
  visitor: on a shared phone the last person's news must not keep arriving.
  """
  def subscribe(user_id, params) do
    %Subscription{user_id: user_id}
    |> Subscription.changeset(params)
    |> Repo.insert(
      on_conflict: {:replace, [:user_id, :p256dh, :auth, :updated_at]},
      conflict_target: :endpoint,
      returning: true
    )
    |> tap(fn result -> with {:ok, _} <- result, do: keep_newest(user_id) end)
  end

  defp keep_newest(nil), do: :ok

  defp keep_newest(user_id) do
    newest =
      from s in Subscription,
        where: s.user_id == ^user_id,
        order_by: [desc: s.updated_at, desc: s.id],
        limit: @most_browsers,
        select: s.id

    Repo.delete_all(
      from s in Subscription, where: s.user_id == ^user_id and s.id not in subquery(newest)
    )
  end

  def unsubscribe(endpoint) when is_binary(endpoint) do
    Repo.delete_all(where(Subscription, endpoint: ^endpoint))
    :ok
  end

  @doc """
  A browser replaced its own subscription (`pushsubscriptionchange`), with no page
  open and nobody signed in. Knowing the old address, which only that browser and
  this server do, is what allows it.
  """
  def renew(old_endpoint, params) when is_binary(old_endpoint) do
    case Repo.get_by(Subscription, endpoint: old_endpoint) do
      nil -> {:error, :unknown}
      subscription -> subscription |> Subscription.changeset(params) |> Repo.update()
    end
  end

  def renew(_old_endpoint, _params), do: {:error, :unknown}

  def reachable?(user_id), do: Subscription |> where(user_id: ^user_id) |> Repo.exists?()

  @doc "Switches a kind of news on or off for someone, on all their browsers."
  def allow(%User{} = user, kind, on?) when kind in @kinds do
    kinds = if on?, do: Enum.uniq([kind | user.push_kinds]), else: user.push_kinds -- [kind]
    user |> Ecto.Changeset.change(push_kinds: kinds) |> Repo.update()
  end

  @doc """
  Forgets visitors' browsers that nothing is waiting for any more.
  """
  def forget_visitors(older_than_days \\ 30) do
    waiting = from r in Reminder, where: not is_nil(r.subscription_id), select: r.subscription_id
    before = DateTime.add(DateTime.utc_now(:second), -older_than_days, :day)

    Subscription
    |> where([s], is_nil(s.user_id) and s.updated_at < ^before and s.id not in subquery(waiting))
    |> Repo.delete_all()
    |> elem(0)
  end

  # ── Sending ───────────────────────────────────────────────────────────

  @doc """
  Sends to all browsers of these people. `kind` is one of `kinds/0`, for those who
  allow it, or `:asked` for something they asked for. Options:

    * `:ttl`: for how many seconds it is still worth delivering to a phone that is
      off or out of reach
    * `:urgent?`: wake a sleeping phone for it
  """
  def to_users(user_ids, kind, message, opts \\ [])
  def to_users([], _kind, _message, _opts), do: :ok

  def to_users(user_ids, kind, message, opts) do
    from(s in Subscription,
      join: u in assoc(s, :user),
      where: u.id in ^user_ids,
      select: s.id
    )
    |> allowed(kind)
    |> Repo.all()
    |> enqueue(message, opts)
  end

  defp allowed(query, :asked), do: query

  defp allowed(query, kind) when kind in @kinds,
    do: where(query, [_s, u], ^kind in u.push_kinds)

  @doc "Sends to the visitors who asked to be reminded of a Gathering."
  def to_visitors(gathering_id, message, opts \\ []) do
    Reminder
    |> where([r], r.gathering_id == ^gathering_id and not is_nil(r.subscription_id))
    |> select([r], r.subscription_id)
    |> Repo.all()
    |> enqueue(message, opts)
  end

  defp enqueue(ids, message, opts) do
    for batch <- Enum.chunk_every(ids, @batch) do
      %{
        subscription_ids: batch,
        message: message,
        ttl: Keyword.get(opts, :ttl, 86_400),
        urgent: Keyword.get(opts, :urgent?, false)
      }
      |> SendPush.new()
      |> Oban.insert!()
    end

    :ok
  end

  @doc """
  Posts one message to one browser: `:ok`, `:gone` when that browser no longer
  wants it (and is forgotten), or `{:error, reason}` when trying again may help.
  """
  def deliver(%Subscription{} = subscription, message, opts \\ []) do
    subscription
    |> request(message, opts)
    |> Keyword.merge(Application.get_env(:khenes, :push_request, []))
    |> Req.post()
    |> case do
      {:ok, %{status: status}} when status in 200..299 ->
        :ok

      {:ok, %{status: status}} when status in [404, 410] ->
        unsubscribe(subscription.endpoint)
        :gone

      {:ok, %{status: status, body: body}} ->
        {:error, {status, body}}

      {:error, reason} ->
        {:error, reason}
    end
  end

  @doc "What is posted for it, as options for `Req`."
  def request(subscription, message, opts) do
    {:ok, p256dh} = Crypto.decode(subscription.p256dh)
    {:ok, auth} = Crypto.decode(subscription.auth)

    headers = [
      {"authorization", Crypto.authorization(subscription.endpoint, key_pair(), subject())},
      {"content-encoding", "aes128gcm"},
      {"content-type", "application/octet-stream"},
      {"ttl", to_string(Keyword.get(opts, :ttl, 86_400))},
      {"urgency", if(opts[:urgent?], do: "high", else: "normal")}
    ]

    [
      url: subscription.endpoint,
      body: Crypto.encrypt(Jason.encode!(message), p256dh, auth),
      headers: headers,
      # Oban tries again, and an address may not send us somewhere else.
      retry: false,
      redirect: false,
      receive_timeout: 10_000
    ]
  end

  # ── Who is sending ────────────────────────────────────────────────────

  @doc "What a browser needs to know to subscribe (`applicationServerKey`)."
  def public_key, do: key_pair() |> elem(0) |> Crypto.encode()

  defp key_pair do
    secret = Application.fetch_env!(:khenes, KhenesWeb.Endpoint)[:secret_key_base]

    # Two hashes and a point on a curve, for every message to every browser.
    case :persistent_term.get(__MODULE__, nil) do
      {^secret, pair} ->
        pair

      _ ->
        pair = Crypto.key_pair(secret)
        :persistent_term.put(__MODULE__, {secret, pair})
        pair
    end
  end

  # Where a push service can find whoever runs this server.
  defp subject do
    uri = KhenesWeb.Endpoint.struct_url()
    "https://#{uri.host}"
  end
end
