defmodule Khenes.Media.GatheringSupervisor do
  @moduledoc """
  Owns what runs for each live stream: its `GatheringPipeline`, and the
  `BrowserBroadcastBridge` in front of it when the host broadcasts from a browser.
  """
  use DynamicSupervisor

  def start_link(init_arg),
    do: DynamicSupervisor.start_link(__MODULE__, init_arg, name: __MODULE__)

  @impl true
  def init(_), do: DynamicSupervisor.init(strategy: :one_for_one)

  def start_gathering(gathering_id, client_ref) do
    # restart: :temporary is load-bearing, not decorative. Membrane.Pipeline's
    # own child_spec defaults to :permanent (like any GenServer), and a
    # DynamicSupervisor honors that regardless of *why* the child exited —
    # including our own deliberate `terminate: :normal` when a Gathering ends.
    # Confirmed against a real RTMP stream: without this, the instant a
    # broadcaster's stream ends, the supervisor "resurrects" the pipeline
    # with the same now-dead client_ref, which calls mark_live! again and
    # flips the Gathering's status back to :live — a zombie that can never
    # actually end again, since no more real RTMP data will ever arrive on
    # that dead connection. A Gathering's pipeline should run exactly once
    # per RTMP connection; a new connection gets a fresh one through
    # RTMPEndpoint's own stream-key validation, never an automatic restart.
    child_spec = %{
      id: {__MODULE__, gathering_id},
      start:
        {Khenes.Media.GatheringPipeline, :start_link,
         [[gathering_id: gathering_id, client_ref: client_ref]]},
      restart: :temporary
    }

    DynamicSupervisor.start_child(__MODULE__, child_spec)
  end

  @doc "The browser bridge for this Gathering, started if it is not running."
  def start_bridge(gathering, take) do
    case DynamicSupervisor.start_child(
           __MODULE__,
           {Khenes.Media.BrowserBroadcastBridge, {gathering, take}}
         ) do
      {:ok, pid} -> {:ok, pid}
      {:error, {:already_started, pid}} -> {:ok, pid}
      error -> error
    end
  end
end
