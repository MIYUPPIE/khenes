defmodule KhenesWeb.UserSocket do
  @moduledoc """
  The only channel mounted here is "broadcast:*" — see
  KhenesWeb.BroadcastChannel and Khenes.Media.BrowserBroadcastBridge for
  the browser-native "go live with no OBS" feature this exists for.
  """

  use Phoenix.Socket

  channel "broadcast:*", KhenesWeb.BroadcastChannel

  # Long enough for the longest service: a host whose connection drops comes back
  # with the token they started with. It opens one Gathering, until that is over.
  @max_token_age 24 * 60 * 60

  @impl true
  def connect(%{"token" => token}, socket, _connect_info) do
    case Phoenix.Token.verify(KhenesWeb.Endpoint, "browser_broadcast", token,
           max_age: @max_token_age
         ) do
      {:ok, claims} -> {:ok, assign(socket, :claims, claims)}
      {:error, _reason} -> :error
    end
  end

  def connect(_params, _socket, _connect_info), do: :error

  @impl true
  def id(_socket), do: nil
end
