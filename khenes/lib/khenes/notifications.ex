defmodule Khenes.Notifications do
  @moduledoc """
  Persisted, in-app notifications — cling (someone started clinging to
  you), comment, reaction, and gathering-live events. `notify/4` inserts
  a row and broadcasts `{:notification_created, notification}` on the
  recipient's `"user:<id>:notifications"` topic — the same topic
  `Workers.NotifyGatheringLive` already used for its ephemeral "live now"
  banner — so a connected LiveView can pick it up alongside that banner.

  Nobody gets notified about their own action (commenting on or
  reacting to your own post, etc.) — `notify/4` is a no-op when the
  actor is the recipient.

  `{:notifications_changed, user_id}` goes out on the same topic when the
  unread count drops, because the inbox was read or a reaction was taken back.
  """

  import Ecto.Query

  alias Khenes.Notifications.Notification
  alias Khenes.{Push, Repo}

  @doc "Creates a notification for `recipient_id`, unless `actor_id` is the recipient themself."
  def notify(recipient_id, actor_id, type, opts \\ [])

  def notify(recipient_id, actor_id, _type, _opts) when recipient_id == actor_id do
    {:ok, nil}
  end

  def notify(recipient_id, actor_id, type, opts) do
    attrs = %{
      recipient_id: recipient_id,
      actor_id: actor_id,
      type: type,
      post_id: Keyword.get(opts, :post_id),
      gathering_id: Keyword.get(opts, :gathering_id),
      reaction_kind: Keyword.get(opts, :reaction_kind)
    }

    %Notification{}
    |> Notification.changeset(attrs)
    |> Repo.insert()
    |> case do
      {:ok, notification} ->
        notification = Repo.preload(notification, actor: :profile)

        Phoenix.PubSub.broadcast(
          Khenes.PubSub,
          "user:#{recipient_id}:notifications",
          {:notification_created, notification}
        )

        push(notification)
        {:ok, notification}

      error ->
        error
    end
  end

  # What one person did to another also reaches their phone. News about
  # Gatherings goes to many at once and is sent by whoever announces it.
  defp push(%{type: :cling} = n),
    do: push(n, "replies", "clings to you now", "/profile/#{n.actor_id}")

  defp push(%{type: :comment} = n),
    do: push(n, "replies", "commented on your post", "/posts/#{n.post_id}")

  defp push(%{type: :reaction, reaction_kind: :torch} = n),
    do: push(n, "reactions", "gave your post a torch", "/posts/#{n.post_id}")

  defp push(%{type: :reaction} = n),
    do: push(n, "reactions", "hearted your post", "/posts/#{n.post_id}")

  defp push(_notification), do: :ok

  defp push(notification, kind, words, path) do
    %{display_name: name, avatar_url: face} = notification.actor.profile

    Push.to_users([notification.recipient_id], kind, %{
      "title" => name,
      "body" => words,
      "path" => path,
      "tag" => path,
      "icon" => face
    })
  end

  @doc """
  The same news for many people at once, about a Gathering: one query for a
  thousand of them. Writes it down and returns the notifications; `announce/1`
  then tells the pages. They are two steps so that the writing can be part of a
  transaction, and nobody is told before it is really there.
  """
  def write_many(recipient_ids, actor_id, type, gathering_id) do
    # The same for all of them, so it is looked up once.
    about =
      Repo.preload(
        %Notification{actor_id: actor_id, gathering_id: gathering_id, type: type},
        [:gathering, actor: :profile]
      )

    recipient_ids
    |> List.delete(actor_id)
    |> Enum.map(fn id ->
      %{about | id: Ecto.UUID.generate(), recipient_id: id, inserted_at: DateTime.utc_now()}
    end)
    |> Enum.chunk_every(1000)
    |> Enum.flat_map(fn some ->
      fields = [:id, :recipient_id, :actor_id, :gathering_id, :type, :inserted_at]
      Repo.insert_all(Notification, Enum.map(some, &Map.take(&1, fields)))
      some
    end)
  end

  @doc "Tells the pages of everyone in `write_many/4`'s answer."
  def announce(notifications) do
    for notification <- notifications do
      Phoenix.PubSub.broadcast(
        Khenes.PubSub,
        "user:#{notification.recipient_id}:notifications",
        {:notification_created, notification}
      )
    end

    :ok
  end

  @doc """
  Takes back what `actor_id` caused, for a heart that was removed again. Without
  this, tapping twice would leave a notification for something that never was.
  """
  def withdraw(actor_id, type, opts) do
    {_, recipients} =
      Notification
      |> where(actor_id: ^actor_id, type: ^type)
      |> where(^opts)
      |> select([n], n.recipient_id)
      |> Repo.delete_all()

    recipients |> Enum.uniq() |> Enum.each(&changed/1)
  end

  defp changed(user_id) do
    Phoenix.PubSub.broadcast(
      Khenes.PubSub,
      "user:#{user_id}:notifications",
      {:notifications_changed, user_id}
    )
  end

  @doc """
  Folds repeats together, newest first: three hearts on one post in one day are
  one entry with three people. Clings stay separate, each can be answered.
  """
  def group(notifications) do
    notifications
    |> Enum.group_by(&group_key/1)
    |> Enum.map(fn {_key, [latest | _] = same} ->
      %{
        id: latest.id,
        type: latest.type,
        reaction_kind: latest.reaction_kind,
        actor_id: latest.actor_id,
        post_id: latest.post_id,
        gathering_id: latest.gathering_id,
        post: latest.post,
        gathering: latest.gathering,
        actors: same |> Enum.map(& &1.actor) |> Enum.reject(&is_nil/1) |> Enum.uniq_by(& &1.id),
        unread?: Enum.any?(same, &is_nil(&1.read_at)),
        inserted_at: latest.inserted_at
      }
    end)
    |> Enum.sort_by(& &1.inserted_at, {:desc, DateTime})
  end

  defp group_key(%{type: type} = n) when type in [:reaction, :comment],
    do: {type, n.reaction_kind, n.post_id, DateTime.to_date(n.inserted_at)}

  defp group_key(n), do: n.id

  @doc "Most recent notifications addressed to `user_id`, newest first."
  def list_for_user(user_id, opts \\ []) do
    limit = Keyword.get(opts, :limit, 50)

    Notification
    |> where(recipient_id: ^user_id)
    |> order_by(desc: :inserted_at, desc: :id)
    |> limit(^limit)
    |> preload([:post, :gathering, actor: :profile])
    |> Repo.all()
  end

  @doc "How many of `user_id`'s notifications are unread — powers the nav bell badge."
  def unread_count(user_id) do
    Notification
    |> where([n], n.recipient_id == ^user_id and is_nil(n.read_at))
    |> Repo.aggregate(:count)
  end

  @doc "Marks every unread notification for `user_id` read in one query. Returns the number updated."
  def mark_all_read(user_id) do
    {count, _} =
      Notification
      |> where([n], n.recipient_id == ^user_id and is_nil(n.read_at))
      |> Repo.update_all(set: [read_at: DateTime.utc_now(:second)])

    if count > 0, do: changed(user_id)
    count
  end
end
