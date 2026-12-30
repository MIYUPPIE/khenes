defmodule Khenes.Media.BrowserBroadcastBridge do
  @moduledoc """
  Lets someone go live from the browser on their phone or laptop, with no OBS.

  The browser records its microphone (webm/opus) and sends it in one-second
  pieces over `KhenesWeb.BroadcastChannel`. This process pipes them into ffmpeg,
  which pushes RTMP to `Khenes.Gatherings.local_ingest_url/1`: a loopback into
  the same server OBS connects to. From `Khenes.Media.RTMPEndpoint` down, a
  browser is just another encoder.

  ## Losing the line

  There is one bridge per Gathering, and it outlives the channel that feeds it.
  When a host's connection drops, ffmpeg simply waits. The browser keeps
  recording, and when it is back it asks which piece is `next` and sends
  everything from there, so nothing that was said is missing. Only after
  `:browser_patience_ms` without a sign of life does the broadcast end, as if the
  host had ended it.

  Meanwhile the room is told: `{:host_away, true | false}` through
  `Khenes.Rooms.host_away/2`.
  """

  use GenServer, restart: :temporary
  require Logger

  alias Khenes.{Gatherings, Rooms}
  alias Khenes.Media.{GatheringPipeline, GatheringRegistry, GatheringSupervisor}

  # How long the browser gets to hand over its last second once it is asked to.
  @last_words_ms 1_500

  # ── Public API ────────────────────────────────────────────────────────

  @doc """
  Connects the calling process to the Gathering's bridge, opening one if there is
  none. Returns the bridge and the number of the piece it expects next.

  `take` is the browser's own name for this one recording. A second tab has
  another, and is told `{:error, :taken}`: two recordings cannot share a stream.

  The caller receives `:finish` when the host ended the Gathering from somewhere
  else, and `{:ffmpeg_exited, status}` when the broadcast broke down.
  """
  @spec attach(map(), String.t()) :: {:ok, pid(), non_neg_integer()} | {:error, :taken}
  def attach(gathering, take) do
    {:ok, bridge} = GatheringSupervisor.start_bridge(gathering, take)

    with {:ok, next} <- GenServer.call(bridge, {:attach, take}), do: {:ok, bridge, next}
  end

  def start_link({gathering, take}),
    do: GenServer.start_link(__MODULE__, {gathering, take}, name: name(gathering.id))

  @doc "One piece of the recording. A piece that has already arrived is ignored."
  def push_chunk(bridge, number, data) when is_integer(number) and is_binary(data),
    do: GenServer.cast(bridge, {:chunk, number, data})

  @doc "The host is done: passes on what has arrived and ends."
  def finish(bridge) when is_pid(bridge) do
    GenServer.stop(bridge, :normal, 5_000)
  catch
    :exit, _ -> :ok
  end

  @doc """
  Asks the browser broadcasting `gathering_id` for its last second and ends.
  `false` when the sound comes from somewhere else.
  """
  @spec ask_to_finish(Ecto.UUID.t()) :: boolean()
  def ask_to_finish(gathering_id) do
    case Registry.lookup(GatheringRegistry, {:browser, gathering_id}) do
      [{bridge, _}] -> send(bridge, :ask_to_finish) == :ask_to_finish
      [] -> false
    end
  end

  defp name(gathering_id), do: {:via, Registry, {GatheringRegistry, {:browser, gathering_id}}}

  # ── The process ───────────────────────────────────────────────────────

  @impl true
  def init({gathering, take}) do
    executable =
      Application.get_env(:khenes, :browser_broadcast_ffmpeg, "ffmpeg")
      |> System.find_executable()

    unless executable, do: raise("ffmpeg executable not found on PATH")

    port =
      Port.open({:spawn_executable, executable}, [
        :binary,
        :exit_status,
        args: ffmpeg_args(Gatherings.local_ingest_url(gathering))
      ])

    Logger.info("browser broadcast bridge started for gathering #{gathering.id}")
    {:ok, %{gathering_id: gathering.id, take: take, port: port, next: 0, line: nil, gone: nil}}
  end

  defp ffmpeg_args(rtmp_url) do
    case Application.get_env(:khenes, :browser_broadcast_ffmpeg_args) do
      fun when is_function(fun, 1) -> fun.(rtmp_url)
      nil -> default_ffmpeg_args(rtmp_url)
    end
  end

  defp default_ffmpeg_args(rtmp_url) do
    ~w(-loglevel error -nostats
       -f webm -i pipe:0
       -c:a aac -b:a 64k -ar 48000
       -f flv) ++ [rtmp_url]
  end

  @impl true
  def handle_call({:attach, take}, _from, %{take: other} = state) when take != other,
    do: {:reply, {:error, :taken}, state}

  def handle_call({:attach, _take}, {pid, _}, state) do
    if state.line, do: Process.demonitor(elem(state.line, 1), [:flush])

    if state.gone do
      Process.cancel_timer(state.gone.timer)
      Rooms.host_away(state.gathering_id, false)
    end

    {:reply, {:ok, state.next}, %{state | line: {pid, Process.monitor(pid)}, gone: nil}}
  end

  @impl true
  def handle_cast({:chunk, number, _data}, %{next: next} = state) when number < next,
    do: {:noreply, state}

  def handle_cast({:chunk, number, data}, state) do
    if Port.info(state.port), do: Port.command(state.port, data)
    {:noreply, %{state | next: number + 1}}
  end

  @impl true
  def handle_info({:DOWN, ref, :process, pid, _reason}, %{line: {pid, ref}} = state) do
    Rooms.host_away(state.gathering_id, true)
    patience = Application.get_env(:khenes, :browser_patience_ms, 60_000)
    gone = %{timer: Process.send_after(self(), :gone, patience), at: DateTime.utc_now(:second)}
    {:noreply, %{state | line: nil, gone: gone}}
  end

  def handle_info(:gone, %{line: nil} = state) do
    Logger.info("the host of gathering #{state.gathering_id} did not come back")
    GatheringPipeline.off_air_since(state.gathering_id, state.gone.at)
    {:stop, :normal, state}
  end

  def handle_info(:ask_to_finish, state) do
    tell(state, :finish)
    Process.send_after(self(), :time_is_up, @last_words_ms)
    {:noreply, state}
  end

  def handle_info(:time_is_up, state), do: {:stop, :normal, state}

  def handle_info({port, {:exit_status, 0}}, %{port: port} = state),
    do: {:stop, :normal, state}

  def handle_info({port, {:exit_status, status}}, %{port: port} = state) do
    Logger.warning(
      "browser broadcast bridge for gathering #{state.gathering_id} ffmpeg exited #{status}"
    )

    tell(state, {:ffmpeg_exited, status})
    {:stop, :normal, state}
  end

  # ffmpeg has nothing to say on its output at this log level.
  def handle_info(_message, state), do: {:noreply, state}

  # Closing the port closes ffmpeg's input. It encodes what it still holds,
  # hangs up, and the pipeline ends the Gathering.
  @impl true
  def terminate(_reason, %{port: port}) do
    if Port.info(port), do: Port.close(port)
    :ok
  end

  defp tell(%{line: {pid, _ref}}, message), do: send(pid, message)
  defp tell(_state, _message), do: :ok
end
