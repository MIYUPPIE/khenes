defmodule Khenes.Push.CryptoTest do
  use ExUnit.Case, async: true

  alias Khenes.Push.Crypto

  defp bytes(text) do
    {:ok, bytes} = Crypto.decode(text)
    bytes
  end

  # RFC 8291, section 5 and appendix A.
  @auth "BTBZMqHH6r4Tts7J_aSIgg"
  @receiver "BCVxsr7N_eNgVRqvHtD0zTZsEc6-VV-JvLexhqUzORcxaOzi6-AYWXvTBHm4bjyPjs7Vd8pZGH6SRpkNtoIAiw4"
  @sender_public "BP4z9KsN6nGRTbVYI_c7VJSPQTBtkgcy27mlmlMoZIIgDll6e3vCYLocInmYWAmS6TlzAC8wEqKK6PBru3jl7A8"
  @sender_private "yfWPiYE-n46HLnH0KqZOF1fJJU3MYrct3AELtAQ-oRw"
  @salt "DGv6ra1nlYgDCS1FRnbzlw"
  @sealed "DGv6ra1nlYgDCS1FRnbzlwAAEABBBP4z9KsN6nGRTbVYI_c7VJSPQTBtkgcy27mlmlMoZIIgDll6e3vCYLocInmYWAmS6TlzAC8wEqKK6PBru3jl7A_yl95bQpu6cVPTpK4Mqgkf1CXztLVBSt2Ks3oZwbuwXPXLWyouBWLVWGNWQexSgSxsj_Qulcy4a-fN"

  test "the example in the standard comes out byte for byte" do
    assert Crypto.encrypt(
             "When I grow up, I want to be a watermelon",
             bytes(@receiver),
             bytes(@auth),
             bytes(@salt),
             {bytes(@sender_public), bytes(@sender_private)}
           ) == bytes(@sealed)
  end

  test "two messages never look alike, even when they say the same" do
    {public, _private} = :crypto.generate_key(:ecdh, :prime256v1)
    seal = fn -> Crypto.encrypt("live", public, bytes(@auth)) end
    refute seal.() == seal.()
  end

  test "the longest message fits in what a push service accepts" do
    {public, _private} = :crypto.generate_key(:ecdh, :prime256v1)
    message = String.duplicate("a", Crypto.most())
    assert byte_size(Crypto.encrypt(message, public, bytes(@auth))) == 4096
  end

  test "the authorization is signed by the key it names, for that push service only" do
    pair = {public, _private} = Crypto.key_pair("a secret")

    # DER writes a number shorter when it starts with zeros, about once in 128.
    for n <- 1..400 do
      header =
        Crypto.authorization("https://push.example/send/#{n}", pair, "https://khenes.example", n)

      assert ["vapid t=" <> token, "k=" <> key] = String.split(header, ", ")
      assert bytes(key) == public

      [head, claims, signature] = String.split(token, ".")
      assert <<r::256, s::256>> = bytes(signature)

      der =
        :public_key.der_encode(:"ECDSA-Sig-Value", {:"ECDSA-Sig-Value", r, s})

      assert :crypto.verify(:ecdsa, :sha256, "#{head}.#{claims}", der, [public, :prime256v1])

      assert Jason.decode!(bytes(claims)) == %{
               "aud" => "https://push.example",
               "exp" => n + 43_200,
               "sub" => "https://khenes.example"
             }
    end
  end

  test "a secret always gives the same key, and another secret another key" do
    assert {<<4, _::binary-size(64)>>, <<_::binary-size(32)>>} = Crypto.key_pair("one")
    assert Crypto.key_pair("one") == Crypto.key_pair("one")
    refute Crypto.key_pair("one") == Crypto.key_pair("two")
  end

  test "reads what browsers write, padded or not, and nothing else" do
    assert Crypto.decode("aGk=") == {:ok, "hi"}
    assert Crypto.decode("aGk") == {:ok, "hi"}
    assert Crypto.decode("not base64!") == :error
    assert Crypto.decode(nil) == :error
  end
end
