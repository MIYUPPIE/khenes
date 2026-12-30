defmodule KhenesWeb.GatheringLive.New do
  @moduledoc """
  "Start Gathering" — creates a scheduled Gathering, then offers two ways
  to actually broadcast: straight from this device's mic (the
  BrowserBroadcast hook + KhenesWeb.BroadcastChannel), or the ingest URL
  for OBS/an external encoder.

  This page deliberately does NOT auto-navigate the broadcaster away once
  the Gathering flips live. That's safe for OBS (the encoder is a
  separate process outside the browser), but for a browser broadcast the
  *tab itself* is the encoder — `push_navigate`-ing away tears down the
  BrowserBroadcast hook's DOM and, with it, the live MediaRecorder/mic
  stream. Confirmed hands-on: the old auto-navigate made a browser
  broadcast go live and die in the same second every time. Instead this
  page just flips a banner in place; viewing as a listener is an
  explicit, new-tab link so the broadcasting tab is never disturbed.

  It's also resumable: `mount/3` always checks
  `Gatherings.get_active_for_user/1` first and, if the broadcaster
  already has a `:scheduled` or `:live` Gathering, drops them straight
  back into that Studio session instead of a blank "create" form. OBS's
  RTMP connection lives entirely server-side and doesn't care whether
  this LiveView is even connected — without this, refreshing the tab
  (or losing it — a crash, an accidental close) after pointing OBS at
  the ingest URL would silently keep broadcasting while the broadcaster
  lost every control over it, and submitting the create form again
  would mint a second, unrelated Gathering with its own stream key
  rather than getting back to the first.
  """

  use KhenesWeb, :live_view

  alias Khenes.{Gatherings, Profiles, Transcripts}
  alias Khenes.Media.{AudioEffects, GatheringPipeline, Transcription}
  alias KhenesWeb.{BroadcastChannel, Presence}

  @max_chat_messages 50
  @max_transcript_segments 100

  @impl true
  def mount(_params, _session, socket) do
    user = socket.assigns.current_scope.user
    broadcaster_profile = Profiles.get_or_create!(user)
    socket = assign(socket, broadcaster_profile: broadcaster_profile)

    # Resume straight into an existing scheduled/live Gathering rather than
    # showing a blank "create" form — see get_active_for_user/1's moduledoc.
    # This makes a page refresh (or reopening the tab) safe at any point
    # during a broadcast, OBS included, since OBS's connection to the RTMP
    # ingest is entirely independent of this LiveView process.
    case Gatherings.get_active_for_user(user.id) do
      nil ->
        {:ok,
         assign(socket,
           gathering: nil,
           broadcast_token: nil,
           live?: false,
           gathering_ended?: false,
           listener_count: 0,
           effect_params: nil,
           chat_messages: [],
           chat_draft: "",
           transcript_segments: [],
           transcript_finalized: false,
           transcription_enabled: true
         )}

      gathering ->
        {:ok, resume(socket, gathering, user)}
    end
  end

  defp resume(socket, gathering, user) do
    Phoenix.PubSub.subscribe(Khenes.PubSub, "gathering:#{gathering.id}")
    Phoenix.PubSub.subscribe(Khenes.PubSub, "gathering:#{gathering.id}:transcript")

    transcript_segments =
      Transcripts.list_for_gathering(gathering.id)
      |> Enum.take(-@max_transcript_segments)
      |> Enum.reverse()

    assign(socket,
      gathering: gathering,
      broadcast_token: BroadcastChannel.broadcast_token(gathering, user),
      live?: gathering.status == :live,
      gathering_ended?: false,
      listener_count: listener_count(gathering.id),
      effect_params: AudioEffects.get_params(user.id),
      chat_messages: [],
      chat_draft: "",
      transcript_segments: transcript_segments,
      transcript_finalized: Transcripts.finalized?(gathering.id),
      transcription_enabled: true
    )
  end

  # Same Presence topic KhenesWeb.GatheringLive.Show tracks listeners on
  # (see its moduledoc) — this page only reads the count, never tracks
  # itself into it, since the broadcaster isn't a listener.
  defp listener_count(gathering_id),
    do: "gathering:#{gathering_id}" |> Presence.list() |> map_size()

  @impl true
  def handle_event("create", %{"gathering" => %{"title" => title}}, socket) do
    user = socket.assigns.current_scope.user

    case Gatherings.create_gathering(user.id, %{"title" => title}) do
      {:ok, gathering} ->
        Phoenix.PubSub.subscribe(Khenes.PubSub, "gathering:#{gathering.id}")
        Phoenix.PubSub.subscribe(Khenes.PubSub, "gathering:#{gathering.id}:transcript")

        {:noreply,
         socket
         |> assign(:gathering, gathering)
         |> assign(:broadcast_token, BroadcastChannel.broadcast_token(gathering, user))
         |> assign(:gathering_ended?, false)
         |> assign(:listener_count, listener_count(gathering.id))
         |> assign(:effect_params, AudioEffects.get_params(user.id))}

      {:error, _changeset} ->
        {:noreply, put_flash(socket, :error, "Give your Gathering a title.")}
    end
  end

  # The broadcaster's "End Gathering" button — works regardless of how
  # they're connected (OBS/RTMP directly, or the browser-mic bridge) and
  # regardless of which device/tab is doing the asking; see
  # GatheringPipeline.stop/1's moduledoc. The UI itself updates via the
  # same {:gathering_ended, id} PubSub message a natural disconnect sends
  # (handled below), not directly here.
  def handle_event("stop_broadcast", _params, socket) do
    GatheringPipeline.stop(socket.assigns.gathering.id)
    {:noreply, socket}
  end

  def handle_event("update_effect", changes, socket) do
    user = socket.assigns.current_scope.user
    gathering = socket.assigns.gathering

    case AudioEffects.update_params(gathering.id, user.id, changes) do
      {:ok, params} -> {:noreply, assign(socket, :effect_params, params)}
      {:error, _changeset} -> {:noreply, socket}
    end
  end

  def handle_event("send_chat", %{"body" => body}, socket) do
    body = String.trim(body)

    if body != "" and socket.assigns.gathering do
      message = %{display_name: socket.assigns.broadcaster_profile.display_name, body: body}

      Phoenix.PubSub.broadcast(
        Khenes.PubSub,
        "gathering:#{socket.assigns.gathering.id}",
        {:chat_message, message}
      )
    end

    {:noreply, assign(socket, :chat_draft, "")}
  end

  def handle_event("toggle_captions", _params, socket) do
    enabled? = !socket.assigns.transcription_enabled
    Transcription.set_enabled(socket.assigns.gathering.id, enabled?)
    {:noreply, assign(socket, :transcription_enabled, enabled?)}
  end

  @impl true
  def handle_info({:chat_message, message}, socket) do
    messages = [message | socket.assigns.chat_messages] |> Enum.take(@max_chat_messages)
    {:noreply, assign(socket, :chat_messages, messages)}
  end

  def handle_info({:transcript_segment, segment}, socket) do
    segments =
      [segment | socket.assigns.transcript_segments] |> Enum.take(@max_transcript_segments)

    {:noreply, assign(socket, :transcript_segments, segments)}
  end

  def handle_info({:transcript_finalized, _id}, socket) do
    gathering_id = socket.assigns.gathering.id
    segments = Transcripts.list_for_gathering(gathering_id)

    {:noreply,
     socket
     |> assign(
       :transcript_segments,
       segments |> Enum.take(-@max_transcript_segments) |> Enum.reverse()
     )
     |> assign(:transcript_finalized, true)}
  end

  def handle_info({:gathering_live, id}, socket) do
    if socket.assigns.gathering && socket.assigns.gathering.id == id do
      # Re-fetch rather than just flipping live?: true — this is what
      # picks up the real started_at the elapsed-timer hook needs, since
      # the Gathering struct in assigns is otherwise a mount-time snapshot
      # that's never refreshed from the DB.
      {:noreply, assign(socket, gathering: Gatherings.get!(id), live?: true)}
    else
      {:noreply, socket}
    end
  end

  def handle_info({:gathering_ended, id}, socket) do
    if socket.assigns.gathering && socket.assigns.gathering.id == id do
      {:noreply, assign(socket, live?: false, gathering_ended?: true)}
    else
      {:noreply, socket}
    end
  end

  # A listener joined or left — KhenesWeb.GatheringLive.Show tracks
  # itself into "gathering:<id>" Presence on join; this page never
  # tracks (the broadcaster isn't a listener), only reads the count.
  def handle_info(%Phoenix.Socket.Broadcast{event: "presence_diff"}, socket) do
    if gathering = socket.assigns.gathering do
      {:noreply, assign(socket, :listener_count, listener_count(gathering.id))}
    else
      {:noreply, socket}
    end
  end

  def handle_info(_msg, socket), do: {:noreply, socket}

  # ── Render ────────────────────────────────────────────────────────────

  # Source tabs are toggled on the client with JS commands, which LiveView
  # keeps applied across patches, so a listener joining mid-broadcast never
  # flips the broadcaster back to the other tab.
  defp show_source(which) do
    other = if which == :device, do: :encoder, else: :device

    JS.show(to: "#source-#{which}")
    |> JS.hide(to: "#source-#{other}")
    |> JS.set_attribute({"aria-selected", "true"}, to: "#tab-#{which}")
    |> JS.set_attribute({"aria-selected", "false"}, to: "#tab-#{other}")
  end

  attr :id, :string, required: true
  attr :label, :string, required: true
  attr :value, :string, required: true

  defp copy_field(assigns) do
    ~H"""
    <div>
      <p class="label">{@label}</p>
      <div
        id={@id}
        phx-hook="CopyToClipboard"
        phx-update="ignore"
        class="well flex items-center gap-3 cursor-pointer"
        title={"Copy #{String.downcase(@label)}"}
      >
        <code data-role="ingest-url" class="flex-1 min-w-0 text-xs break-all">{@value}</code>
        <span data-role="idle" class="shrink-0 text-ink-3">
          <.icon name="hero-clipboard-document" class="size-4" />
        </span>
        <span data-role="copied" class="hidden shrink-0 text-ok">
          <.icon name="hero-check" class="size-4" />
        </span>
      </div>
    </div>
    """
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} active={:studio}>
      <div class="mx-auto max-w-2xl">
        <.page_header
          :if={!@gathering}
          title="Go live"
          subtitle="Name your Gathering, then choose how to send your audio."
        />

        <form :if={!@gathering} class="border-t border-rule pt-6 space-y-4" phx-submit="create">
          <label class="block">
            <span class="label">Gathering title</span>
            <input
              type="text"
              name="gathering[title]"
              placeholder="What are we gathering for today?"
              class="field"
              required
            />
          </label>
          <button type="submit" class="btn btn-primary btn-lg w-full">Open the studio</button>
        </form>

        <div :if={@gathering} class="space-y-6">
          <header class="space-y-3 border-b border-rule pb-5">
            <span :if={@live?} class="live">Live</span>
            <span :if={!@live?} class="meta">Waiting for audio</span>
            <h1 class="title">{@gathering.title}</h1>
            <p :if={@live?} class="text-ink-2">You're live. Listeners can join now.</p>
            <p :if={!@live?} class="text-ink-2">Waiting for your broadcast to start…</p>

            <div :if={@live?} class="flex items-center gap-6 text-sm">
              <span class="flex items-center gap-1.5" title="Time live">
                <.icon name="hero-clock" class="size-4 text-ink-3" />
                <span
                  id="elapsed-timer"
                  phx-hook="ElapsedTimer"
                  phx-update="ignore"
                  data-started-at={
                    @gathering.started_at && DateTime.to_unix(@gathering.started_at, :millisecond)
                  }
                  class="tabular-nums"
                >
                  00:00
                </span>
              </span>
              <span class="flex items-center gap-1.5" title="Currently listening">
                <.icon name="hero-user-group" class="size-4 text-ink-3" />
                {@listener_count} {if @listener_count == 1, do: "listener", else: "listeners"}
              </span>
            </div>

            <div class="flex flex-wrap gap-2">
              <a
                :if={@live?}
                href={~p"/gatherings/#{@gathering.id}"}
                target="_blank"
                class="btn btn-sm"
              >
                <.icon name="hero-arrow-top-right-on-square" /> View as a listener
              </a>
              <button
                :if={!@gathering_ended?}
                type="button"
                phx-click="stop_broadcast"
                phx-disable-with="Ending…"
                data-confirm="End this Gathering now? Your OBS/encoder connection will be dropped and listeners disconnected."
                class="btn btn-quiet btn-sm text-red!"
              >
                <.icon name="hero-stop-circle" /> End Gathering
              </button>
            </div>
          </header>

          <section class="panel">
            <div class="tabs -mt-2 mb-5" role="tablist">
              <button
                type="button"
                id="tab-device"
                role="tab"
                aria-selected="true"
                class="tab"
                phx-click={show_source(:device)}
              >
                This device
              </button>
              <button
                type="button"
                id="tab-encoder"
                role="tab"
                aria-selected="false"
                class="tab"
                phx-click={show_source(:encoder)}
              >
                External encoder
              </button>
            </div>

            <div id="source-device" role="tabpanel">
              <div
                id="browser-broadcast"
                phx-hook="BrowserBroadcast"
                phx-update="ignore"
                data-gathering-id={@gathering.id}
                data-token={@broadcast_token}
                class="space-y-4"
              >
                <label class="block">
                  <span class="label">Microphone</span>
                  <select data-role="device-select" class="field"></select>
                  <span class="meta block mt-1.5">
                    You can switch microphones mid-broadcast without dropping the stream.
                  </span>
                </label>

                <div data-role="idle" class="space-y-3">
                  <button type="button" data-action="start" class="btn btn-primary btn-lg w-full">
                    <.icon name="hero-microphone" class="size-5" /> Go live from this device
                  </button>
                  <p data-role="unsupported" class="hidden note note-alert">
                    Your browser can't broadcast from the microphone. Use the external encoder tab.
                  </p>
                </div>

                <div
                  data-role="live"
                  class="hidden note note-alert flex items-center justify-between gap-3"
                >
                  <span class="live">Broadcasting from this device</span>
                  <button type="button" data-action="stop" class="btn btn-primary btn-sm">Stop</button>
                </div>

                <p data-role="error" class="hidden note note-alert"></p>
              </div>
            </div>

            <div id="source-encoder" role="tabpanel" style="display: none" class="space-y-4">
              <p class="text-sm leading-relaxed text-ink-2">
                OBS and Streamlabs ask for a <strong>Server</strong>
                and a <strong>Stream Key</strong>
                as two separate fields. Paste each into its own field. If you paste the combined URL
                into "Server" and leave "Stream Key" blank, the connection will be rejected.
              </p>

              <.copy_field id="server-url-copy" label="Server" value={Gatherings.server_url()} />
              <.copy_field id="stream-key-copy" label="Stream key" value={@gathering.stream_key} />

              <p class="text-sm text-ink-2">
                Encoders with a single field (ffmpeg, hardware mixers, Audio Hijack) can use the
                combined address instead.
              </p>
              <.copy_field
                id="ingest-url-copy"
                label="Ingest URL"
                value={Gatherings.ingest_url(@gathering)}
              />

              <p class="note">
                For speech, set the audio bitrate to <strong>48–64 kbps AAC-HE</strong>. Your
                listeners on mobile data will use far less, and voices stay clear.
              </p>
            </div>
          </section>

          <.effects_panel params={@effect_params} />

          <.transcript_panel
            segments={@transcript_segments}
            gathering_id={@gathering.id}
            finalized={@transcript_finalized}
            show_toggle={true}
            enabled={@transcription_enabled}
          />

          <.chat_panel messages={@chat_messages} draft={@chat_draft} />
        </div>
      </div>
    </Layouts.app>
    """
  end
end
