defmodule KhenesWeb.BroadcastChannel do
  @moduledoc """
  The line a browser broadcasts over (topic `"broadcast:<gathering_id>"`). It
  carries numbered pieces of the recording to
  `Khenes.Media.BrowserBroadcastBridge`, which explains the rest.

  Joining needs the token the studio page signs (`broadcast_token/2`): it names
  one Gathering and its owner. `take` names the recording, and the reply says
  which piece of it to send first: 0 for a new one, more after a lost connection.
  Refused as `"over"` once the Gathering has ended (or its server went down), `"taken"` while another tab or
  device is broadcasting it, and `"unauthorized"` otherwise.

  From the browser:

    * `chunk`, binary: a 32-bit number and one piece of webm
    * `finish`: that was the last one

  To the browser:

    * `finish`: the host ended the Gathering elsewhere; send the last second
    * `broadcast_error`: it broke down
  """

  use KhenesWeb, :channel

  alias Khenes.Gatherings
  alias Khenes.Media.{BrowserBroadcastBridge, GatheringPipeline}

  @doc "Signs a token scoping browser-broadcast access to one gathering, one owner."
  def broadcast_token(gathering, user) do
    Phoenix.Token.sign(KhenesWeb.Endpoint, "browser_broadcast", %{
      gathering_id: gathering.id,
      user_id: user.id
    })
  end

  @impl true
  def join("broadcast:" <> gathering_id, %{"take" => take}, socket) when is_binary(take) do
    with {:ok, gathering} <- authorize(gathering_id, socket.assigns.claims),
         {:ok, bridge, next} <- BrowserBroadcastBridge.attach(gathering, take) do
      {:ok, %{next: next}, assign(socket, :bridge, bridge)}
    else
      {:error, reason} -> {:error, %{reason: to_string(reason)}}
    end
  end

  defp authorize(gathering_id, claims) do
    with true <- to_string(claims.gathering_id) == gathering_id,
         gathering <- Gatherings.get!(gathering_id),
         true <- gathering.user_id == claims.user_id do
      if gathering.status == :ended or GatheringPipeline.end_if_abandoned(gathering),
        do: {:error, "over"},
        else: {:ok, gathering}
    else
      _ -> {:error, "unauthorized"}
    end
  end

  @impl true
  def handle_in("chunk", {:binary, <<number::32, data::binary>>}, socket) do
    BrowserBroadcastBridge.push_chunk(socket.assigns.bridge, number, data)
    {:noreply, socket}
  end

  def handle_in("finish", _params, socket) do
    BrowserBroadcastBridge.finish(socket.assigns.bridge)
    {:stop, :normal, socket}
  end

  @impl true
  def handle_info(:finish, socket) do
    push(socket, "finish", %{})
    {:noreply, socket}
  end

  def handle_info({:ffmpeg_exited, status}, socket) do
    push(socket, "broadcast_error", %{status: status})
    {:stop, :normal, socket}
  end
end
