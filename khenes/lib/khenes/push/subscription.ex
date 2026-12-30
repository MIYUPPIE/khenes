defmodule Khenes.Push.Subscription do
  @moduledoc """
  One browser that agreed to be told things. The address in it belongs to the
  browser maker's push service, and this server posts to it, so only the services
  we know are accepted: an address made up by someone could point anywhere,
  including at machines only this server can reach.
  """
  use Ecto.Schema
  import Ecto.Changeset

  alias Khenes.Push.Crypto

  # Chrome, Opera and Samsung Internet; Firefox; Safari; Edge. Google does not keep
  # to one name (fcm.googleapis.com, but also jmt17.google.com), so all of its own.
  @services ~w(googleapis.com google.com push.services.mozilla.com push.apple.com
               notify.windows.com)

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "push_subscriptions" do
    belongs_to :user, Khenes.Accounts.User

    field :endpoint, :string
    field :p256dh, :string
    field :auth, :string

    timestamps(type: :utc_datetime)
  end

  @doc "`params` is what `PushSubscription.toJSON()` gives in the browser."
  def changeset(subscription, params) do
    params = if is_map(params), do: params, else: %{}
    keys = if is_map(params["keys"]), do: params["keys"], else: %{}
    flat = %{endpoint: params["endpoint"], p256dh: keys["p256dh"], auth: keys["auth"]}

    subscription
    |> cast(flat, [:endpoint, :p256dh, :auth])
    |> validate_required([:endpoint, :p256dh, :auth])
    |> validate_length(:endpoint, max: 2048)
    |> validate_change(:endpoint, fn :endpoint, url ->
      if service?(URI.parse(url)), do: [], else: [endpoint: "is not a push service we know"]
    end)
    |> validate_change(:p256dh, fn :p256dh, key ->
      if match?({:ok, <<4, _::binary-size(64)>>}, Crypto.decode(key)),
        do: [],
        else: [p256dh: "is not a key"]
    end)
    |> validate_change(:auth, fn :auth, secret ->
      if match?({:ok, <<_::binary-size(16)>>}, Crypto.decode(secret)),
        do: [],
        else: [auth: "is not a secret"]
    end)
    |> unique_constraint(:endpoint)
  end

  defp service?(%URI{scheme: "https", host: host, port: 443, userinfo: nil}) when is_binary(host),
    do: Enum.any?(@services, &(host == &1 or String.ends_with?(host, "." <> &1)))

  defp service?(_uri), do: false
end
