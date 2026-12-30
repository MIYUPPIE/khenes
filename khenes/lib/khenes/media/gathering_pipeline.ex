defmodule Khenes.Media.GatheringPipeline do
  @moduledoc """
  One supervised Membrane pipeline per live Gathering.

  Flow:  RTMP ingest (OBS / mobile encoder) -> demux -> AAC audio
         -> decode to PCM -> live effects chain -> re-encode to AAC
         -> HLS packager -> Khenes.Media.SegmentStorage (disk + DB + PubSub)

  The decode/effects/encode detour is `Khenes.Media.Audio.AACDecoder` ->
  `Khenes.Media.Audio.EffectsFilter` -> `Khenes.Media.Audio.Transcriber` ->
  `Khenes.Media.Audio.AACEncoder` — gain, noise gate, EQ, compressor,
  reverb, and limiter, applied live and controllable in real time via
  `handle_call/3` below, from `Khenes.Media.AudioEffects`, followed by
  live captioning (also live-toggled via `handle_call/3`, from
  `Khenes.Media.Transcription`) that taps the same cleaned-up PCM without
  altering it. It runs for every broadcaster regardless of how they
  connect (OBS/RTMP directly, or the browser-mic bridge via
  `Khenes.Media.BrowserBroadcastBridge`, which itself just loops back into
  this same RTMP ingest) — see `Khenes.Media.Audio.EffectsChain`'s
  moduledoc for the DSP chain itself, `Khenes.Media.Audio.Transcriber`'s
  moduledoc for why captioning sits where it does, and
  `Khenes.Media.Audio.FFmpegPort` for why AAC<->PCM conversion goes
  through ffmpeg rather than a native Membrane codec plugin.

  Design decisions:

    * Audio-only. We take only the :audio pad from the RTMP source. If a
      broadcaster sends video we simply ignore it (cheapest possible "audio
      platform" guarantee).

    * `target_window_duration: :infinity` + `persist?: true` keeps EVERY
      segment in the playlist for the whole Gathering. That is what makes
      listener-side "record from any point" and full replay free: the
      archive is a by-product of the live stream itself.

    * Segment duration of 4s is the sweet spot for radio-style audio:
      ~8-12s end-to-end latency and small enough segments that a
      "record" click has 4s granularity.
  """

  use Membrane.Pipeline

  alias Khenes.Media.Audio.{AACDecoder, AACEncoder, EffectsFilter, Transcriber}
  alias Khenes.Media.{AudioEffects, BrowserBroadcastBridge, RTMPEndpoint}
  alias Membrane.HTTPAdaptiveStream.SinkBin
  alias Membrane.Time

  @segment_duration Time.seconds(4)

  # How long an ending Gathering may take to write out its last words. It is
  # about four seconds in practice; past this it is ended with what there is.
  @goodbye_ms 12_000

  # ── Public API ────────────────────────────────────────────────────────

  @doc """
  Started by Khenes.Media.GatheringSupervisor when a broadcaster's RTMP
  client connects and the stream key is validated.
  """
  def start_link(opts) do
    Membrane.Pipeline.start_link(__MODULE__, opts,
      name: via_tuple(Keyword.fetch!(opts, :gathering_id))
    )
  end

  def via_tuple(gathering_id),
    do: {:via, Registry, {Khenes.Media.GatheringRegistry, gathering_id}}

  @doc """
  Ends a Gathering because its host asked to, however their sound comes in.

  A browser is asked for its last second; any other encoder is hung up on. The
  rest is what happens when one disconnects by itself: everything it sent is
  processed and written, and only then is the Gathering over. Stopping the
  pipeline on the spot would lose whatever was still inside it, which is the last
  few seconds of every recording.

  Without a pipeline (nothing ever connected, or it is already gone) the row is
  ended directly.
  """
  @spec stop(Ecto.UUID.t()) :: :ok
  def stop(gathering_id) do
    case Registry.lookup(Khenes.Media.GatheringRegistry, gathering_id) do
      [{pid, _}] -> Membrane.Pipeline.call(pid, :stop_broadcast)
      [] -> end_gathering_once(gathering_id)
    end

    :ok
  end

  @doc """
  Ends a Gathering that is marked live with no pipeline behind it: the server
  went down while it was on the air. It cannot be picked up again, because a
  second pipeline would number its segments from the start over the first one's.
  What was heard until then becomes the recording, as with any other ending.

  Says whether that was the case. One that has a pipeline is left alone.
  """
  @spec end_if_abandoned(map()) :: boolean()
  def end_if_abandoned(%{id: id, status: :live}) do
    if running?(id) do
      false
    else
      end_gathering_once(id, Khenes.Gatherings.last_heard(id))
      true
    end
  end

  def end_if_abandoned(_gathering), do: false

  defp running?(gathering_id),
    do: Registry.lookup(Khenes.Media.GatheringRegistry, gathering_id) != []

  @doc """
  The host was last heard at `at`, however long it took to be sure they were
  gone. A Gathering lasts as long as its host was on the air.
  """
  @spec off_air_since(Ecto.UUID.t(), DateTime.t()) :: :ok
  def off_air_since(gathering_id, at) do
    with [{pid, _}] <- Registry.lookup(Khenes.Media.GatheringRegistry, gathering_id),
         do: send(pid, {:off_air_since, at})

    :ok
  end

  # ── Pipeline ──────────────────────────────────────────────────────────

  @impl true
  def handle_init(_ctx, opts) do
    gathering_id = Keyword.fetch!(opts, :gathering_id)
    client_ref = Keyword.fetch!(opts, :client_ref)

    output_dir = Khenes.Media.segment_dir(gathering_id)
    File.mkdir_p!(output_dir)

    %{user_id: user_id} = Khenes.Gatherings.get!(gathering_id)
    initial_effect_params = AudioEffects.get_params(user_id)

    spec = [
      # 1. RTMP ingest. `client_ref` comes from Membrane.RTMPServer's
      #    handle_new_client callback (see Khenes.Media.RTMPEndpoint).
      child(:source, %Membrane.RTMP.SourceBin{client_ref: client_ref}),

      # 2. HLS sink writing through our custom storage module.
      child(:hls, %SinkBin{
        manifest_name: "index",
        manifest_module: Membrane.HTTPAdaptiveStream.HLS,
        target_window_duration: :infinity,
        persist?: true,
        storage: %Khenes.Media.SegmentStorage{
          gathering_id: gathering_id,
          directory: output_dir
        }
      }),

      # 3. Audio only: parse AAC out of the RTMP/FLV container, decode to
      #    raw PCM, run the live effects chain, re-encode to AAC, then
      #    re-parse the encoder's raw ADTS byte stream back into properly
      #    framed AAC access units (exactly the framing step the original
      #    single-parser pipeline did directly on the RTMP source) before
      #    handing off to the HLS packager.
      get_child(:source)
      |> via_out(:audio)
      |> child(:aac_parser_in, %Membrane.AAC.Parser{out_encapsulation: :ADTS})
      |> child(:aac_decoder, AACDecoder)
      |> child(:effects, %EffectsFilter{initial_params: initial_effect_params})
      |> child(:transcriber, %Transcriber{gathering_id: gathering_id})
      |> child(:aac_encoder, AACEncoder)
      |> child(:aac_parser_out, %Membrane.AAC.Parser{
        out_encapsulation: :none,
        output_config: :esds
      })
      |> via_in(Pad.ref(:input, :audio),
        options: [encoding: :AAC, segment_duration: @segment_duration]
      )
      |> get_child(:hls)
    ]

    state = %{gathering_id: gathering_id, client_ref: client_ref, stopped_at: nil}

    # Flip the Gathering live in the DB and tell every Clinger's feed.
    Khenes.Gatherings.mark_live!(gathering_id)

    Phoenix.PubSub.broadcast(
      Khenes.PubSub,
      "gathering:#{gathering_id}",
      {:gathering_live, gathering_id}
    )

    # The growth loop: fan out "X is live now" to every Clinger.
    %{gathering_id: gathering_id}
    |> Khenes.Workers.NotifyGatheringLive.new()
    |> Oban.insert()

    {[spec: spec], state}
  end

  # Live effects control — called synchronously by Khenes.Media.AudioEffects
  # via Membrane.Pipeline.call/2 whenever a broadcaster moves a slider in
  # the effects panel while this Gathering is live. Forwarded to the
  # :effects child as a parent notification; see
  # Khenes.Media.Audio.EffectsFilter.handle_parent_notification/3.
  @impl true
  def handle_call({:update_effect_params, changes}, _ctx, state) do
    {[notify_child: {:effects, {:update_params, changes}}, reply: :ok], state}
  end

  # Live captions on/off — see Khenes.Media.Transcription.set_enabled/2.
  @impl true
  def handle_call({:set_transcription_enabled, enabled?}, _ctx, state) do
    {[notify_child: {:transcriber, {:set_enabled, enabled?}}, reply: :ok], state}
  end

  # The host ended the Gathering: see stop/1.
  @impl true
  def handle_call(:stop_broadcast, _ctx, state) do
    unless BrowserBroadcastBridge.ask_to_finish(state.gathering_id),
      do: RTMPEndpoint.hang_up(state.client_ref)

    Process.send_after(self(), :goodbye, @goodbye_ms)
    # The host was on the air until now, not until the last segment is written.
    {[reply: :ok], %{state | stopped_at: state.stopped_at || DateTime.utc_now(:second)}}
  end

  @impl true
  def handle_info({:off_air_since, at}, _ctx, state),
    do: {[], %{state | stopped_at: state.stopped_at || at}}

  # The last words are taking too long. End with what there is.
  @impl true
  def handle_info(:goodbye, _ctx, state) do
    end_gathering_once(state.gathering_id, state.stopped_at)
    {[terminate: :normal], state}
  end

  # Broadcaster disconnected / ended the Gathering.
  #
  # NOTE: `:hls` is a Bin (SinkBin), not a plain element — `Membrane.Bin`
  # has its *own* `handle_element_end_of_stream/4` callback, so when its
  # internal `:sink` child finishes, SinkBin's own implementation handles
  # that internally and (per its source) tells its parent via
  # `notify_parent: :end_of_stream`, which arrives here as a child
  # notification, not as `handle_element_end_of_stream(:hls, ...)` on the
  # pipeline. Confirmed by hand against a real RTMP push: the pipeline's
  # own end-of-stream callback for `:hls` never fired at all; this did.
  @impl true
  def handle_child_notification(:end_of_stream, :hls, _ctx, state) do
    end_gathering_once(state.gathering_id, state.stopped_at)
    {[terminate: :normal], state}
  end

  def handle_child_notification(_notification, _child, _ctx, state), do: {[], state}

  # Every way a Gathering can end comes through here, and more than one can
  # happen at once (an encoder that disconnects while its host presses End).
  # Only the first counts; a second archive job would publish the replay twice.
  defp end_gathering_once(gathering_id, at \\ nil) do
    if Khenes.Gatherings.mark_ended!(gathering_id, at || DateTime.utc_now(:second)) == :ok do
      Khenes.Recordings.finish_all(gathering_id)

      Phoenix.PubSub.broadcast(
        Khenes.PubSub,
        "gathering:#{gathering_id}",
        {:gathering_ended, gathering_id}
      )

      # Archive job: uploads the full segment set to R2 and creates the
      # replay Post on the broadcaster's profile.
      %{gathering_id: gathering_id}
      |> Khenes.Workers.ArchiveGathering.new()
      |> Oban.insert()
    end
  end
end
