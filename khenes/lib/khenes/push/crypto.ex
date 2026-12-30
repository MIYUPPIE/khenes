defmodule Khenes.Push.Crypto do
  @moduledoc """
  The two standards behind a web push message, on nothing but Erlang's own
  `:crypto`: the encryption that lets only the receiving browser read it
  (RFC 8291, `aes128gcm`), and the signature that tells the push service who is
  sending (RFC 8292, VAPID).

  Written here because the libraries for it did not fit: the most used one still
  encrypts with `aesgcm`, a draft that the final standard replaced, and others
  need a newer Erlang or an HTTP client this project keeps out. The test runs
  the worked example from RFC 8291 through it, byte for byte.
  """

  @curve :prime256v1
  # One record holds the whole message. Push services take 4096 bytes in all.
  @record_size 4096
  @most 3993

  @doc "The longest message that fits, in bytes."
  def most, do: @most

  @doc """
  Encrypts `message` for a browser's `p256dh` key and `auth` secret (both raw
  bytes). `salt` and `sender`, a `{public, private}` pair, are made fresh for
  every message; only the test passes them.
  """
  def encrypt(message, p256dh, auth, salt \\ nil, sender \\ nil)
      when byte_size(message) <= @most do
    salt = salt || :crypto.strong_rand_bytes(16)
    {public, private} = sender || :crypto.generate_key(:ecdh, @curve)
    shared = :crypto.compute_key(:ecdh, p256dh, private, @curve)

    secret = hkdf(auth, shared, "WebPush: info" <> <<0>> <> p256dh <> public, 32)
    key = hkdf(salt, secret, "Content-Encoding: aes128gcm" <> <<0>>, 16)
    nonce = hkdf(salt, secret, "Content-Encoding: nonce" <> <<0>>, 12)

    # The 2 marks the last record.
    {sealed, tag} =
      :crypto.crypto_one_time_aead(:aes_128_gcm, key, nonce, message <> <<2>>, <<>>, true)

    salt <> <<@record_size::32, byte_size(public)>> <> public <> sealed <> tag
  end

  @doc """
  The `authorization` header for the push service at `endpoint`. `subject` is
  where its operator can reach the sender. It holds for twelve hours; the
  standard allows no more than a day.
  """
  def authorization(endpoint, {public, private}, subject, now \\ System.system_time(:second)) do
    %URI{scheme: scheme, authority: authority} = URI.parse(endpoint)

    claims = %{aud: "#{scheme}://#{authority}", exp: now + 12 * 3600, sub: subject}
    unsigned = encode(~s({"typ":"JWT","alg":"ES256"})) <> "." <> encode(Jason.encode!(claims))
    signature = :crypto.sign(:ecdsa, :sha256, unsigned, [private, @curve])

    "vapid t=#{unsigned}.#{encode(raw(signature))}, k=#{encode(public)}"
  end

  @doc """
  The sender's key pair, worked out from a secret the server already has. The
  same secret always gives the same pair, so there is nothing more to configure
  or to lose. Browsers are tied to the public half: with another secret they
  subscribe again on their next visit.
  """
  def key_pair(secret) do
    # A P-256 private key is any number from 1 up to just under 2^256. Hashing
    # lands outside that about once in four billion times; then hash again.
    Stream.iterate(0, &(&1 + 1))
    |> Enum.find_value(fn n ->
      private = hkdf("khenes", secret, "web push #{n}", 32)

      try do
        {public, ^private} = :crypto.generate_key(:ecdh, @curve, private)
        {public, private}
      rescue
        _ -> nil
      end
    end)
  end

  @doc "URL-safe base64 without padding, as every part of web push writes bytes."
  def encode(bytes), do: Base.url_encode64(bytes, padding: false)

  @doc "The reverse, also of what a browser padded. `:error` when it is not base64."
  def decode(text) when is_binary(text),
    do: text |> String.trim_trailing("=") |> Base.url_decode64(padding: false)

  def decode(_other), do: :error

  # HKDF with SHA-256, for at most one block of output, which is all this needs.
  defp hkdf(salt, input, info, length) do
    key = :crypto.mac(:hmac, :sha256, salt, input)
    :hmac |> :crypto.mac(:sha256, key, info <> <<1>>) |> binary_part(0, length)
  end

  # Erlang signs in DER; a JWT wants the two numbers side by side, 32 bytes each.
  defp raw(<<0x30, _size, 0x02, n, r::binary-size(n), 0x02, m, s::binary-size(m)>>),
    do: fixed(r) <> fixed(s)

  defp fixed(number) do
    number = :binary.decode_unsigned(number)
    <<number::unsigned-size(256)>>
  end
end
