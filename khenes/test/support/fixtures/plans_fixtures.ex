defmodule Khenes.PlansFixtures do
  @moduledoc "Planned Gatherings, and browsers that can be reached."

  alias Khenes.Gatherings.Gathering
  alias Khenes.{Plans, Push, Repo}

  @doc "A plan `minutes` from now, in Lagos. Takes any field of the form."
  def plan_fixture(user, minutes \\ 24 * 60, fields \\ %{}) do
    {:ok, plan} = Plans.plan(user.id, plan_fields(minutes, fields))
    plan
  end

  # Lagos is an hour ahead of UTC all year.
  def plan_fields(minutes, fields \\ %{}) do
    local =
      DateTime.utc_now(:second) |> DateTime.add(minutes + 60, :minute) |> DateTime.to_naive()

    Map.merge(
      %{
        "title" => "Sunday service",
        "local_time" => NaiveDateTime.to_iso8601(local),
        "time_zone" => "Africa/Lagos"
      },
      fields
    )
  end

  @doc "As if it had been planned for `minutes` from now all along."
  def move_to(%Gathering{} = plan, minutes, changes \\ []) do
    at = DateTime.add(DateTime.utc_now(:second), minutes, :minute)
    local = at |> DateTime.add(60, :minute) |> DateTime.to_naive()

    plan
    |> Ecto.Changeset.change([scheduled_for: at, local_time: local, reminded_at: nil] ++ changes)
    |> Repo.update!()
  end

  @doc "What a browser hands over, with the private half to read messages with."
  def browser(name \\ "a") do
    {public, private} = :crypto.generate_key(:ecdh, :prime256v1)
    auth = :crypto.strong_rand_bytes(16)
    unique = System.unique_integer([:positive])

    %{
      private: private,
      public: public,
      auth: auth,
      params: %{
        "endpoint" => "https://fcm.googleapis.com/fcm/send/#{name}-#{unique}",
        "expirationTime" => nil,
        "keys" => %{
          "p256dh" => Base.url_encode64(public, padding: false),
          "auth" => Base.url_encode64(auth, padding: false)
        }
      }
    }
  end

  def subscribe(user, browser \\ browser()) do
    {:ok, subscription} = Push.subscribe(user && user.id, browser.params)
    subscription
  end

  @doc "Reads a message the way the browser would, written from RFC 8291 on its own."
  def read(browser, <<salt::binary-16, 4096::32, 65, sender::binary-65, sealed::binary>>) do
    shared = :crypto.compute_key(:ecdh, sender, browser.private, :prime256v1)
    info = "WebPush: info\0" <> browser.public <> sender
    secret = hkdf(browser.auth, shared, info, 32)
    key = hkdf(salt, secret, "Content-Encoding: aes128gcm\0", 16)
    nonce = hkdf(salt, secret, "Content-Encoding: nonce\0", 12)
    size = byte_size(sealed) - 16
    <<text::binary-size(size), tag::binary-16>> = sealed
    plain = :crypto.crypto_one_time_aead(:aes_128_gcm, key, nonce, text, "", tag, false)
    plain |> String.trim_trailing(<<2>>) |> Jason.decode!()
  end

  defp hkdf(salt, input, info, length) do
    :hmac
    |> :crypto.mac(:sha256, :crypto.mac(:hmac, :sha256, salt, input), info <> <<1>>)
    |> binary_part(0, length)
  end
end
