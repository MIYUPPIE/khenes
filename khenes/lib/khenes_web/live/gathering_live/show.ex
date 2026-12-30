defmodule KhenesWeb.GatheringLive.Show do
  @moduledoc """
  Listener view of a live Gathering: HLS player, live listener count via
  Presence, the Record -> Stop -> Download flow, and in-Gathering chat
  (ephemeral — no persistence, just PubSub on the same `gathering:<id>`
  topic used for lifecycle events).

  The player itself is a tiny JS hook using hls.js (vendored, ESM) —
  LiveView owns all state, the hook only attaches the manifest URL to
  an <audio> element.
  """

  use KhenesWeb, :live_view

  alias Khenes.{Gatherings, Media, Profiles, Recordings, Transcripts}
  alias KhenesWeb.Presence

  @segment_duration_s 4
  @max_chat_messages 50
  @max_transcript_segments 100

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    gathering = Gatherings.get!(id)
    topic = "gathering:#{gathering.id}"
    user = socket.assigns.current_scope && socket.assigns.current_scope.user
    viewer_profile = if user, do: Profiles.get_or_create!(user), else: %{display_name: "Listener"}

    if connected?(socket) do
      Phoenix.PubSub.subscribe(Khenes.PubSub, topic)
      Phoenix.PubSub.subscribe(Khenes.PubSub, "#{topic}:segments")
      Phoenix.PubSub.subscribe(Khenes.PubSub, "#{topic}:transcript")

      if user do
        Phoenix.PubSub.subscribe(Khenes.PubSub, "user:#{user.id}:recordings")

        {:ok, _} =
          Presence.track(self(), topic, user.id, %{joined_at: System.system_time(:second)})
      else
        {:ok, _} =
          Presence.track(self(), topic, "anon:#{Ecto.UUID.generate()}", %{
            joined_at: System.system_time(:second)
          })
      end
    end

    recording = if user, do: Recordings.active_for(user.id, gathering.id), else: nil

    {:ok,
     socket
     |> assign(:gathering, gathering)
     |> assign(:viewer_profile, viewer_profile)
     |> assign(:listener_count, topic |> Presence.list() |> map_size())
     |> assign(:recording, recording)
     |> assign(:head_sequence, Media.current_sequence(gathering.id))
     |> assign(:download_url, nil)
     |> assign(:chat_messages, [])
     |> assign(:chat_draft, "")
     |> assign(:manifest_url, Gatherings.manifest_url(gathering))
     |> assign_transcript(gathering.id)}
  end

  # ── Events ────────────────────────────────────────────────────────────

  @impl true
  def handle_event("record", _params, socket) do
    case socket.assigns.current_scope && socket.assigns.current_scope.user do
      nil ->
        {:noreply, push_navigate(socket, to: ~p"/users/log-in")}

      user ->
        {:ok, recording} = Recordings.start_recording(user.id, socket.assigns.gathering.id)
        {:noreply, assign(socket, :recording, recording)}
    end
  end

  def handle_event("record_from_start", _params, socket) do
    case socket.assigns.current_scope && socket.assigns.current_scope.user do
      nil ->
        {:noreply, push_navigate(socket, to: ~p"/users/log-in")}

      user ->
        {:ok, recording} = Recordings.record_from_start(user.id, socket.assigns.gathering.id)
        {:noreply, assign(socket, :recording, recording)}
    end
  end

  def handle_event("stop_recording", _params, socket) do
    if socket.assigns.recording do
      {:ok, recording} = Recordings.stop_recording(socket.assigns.recording)
      {:noreply, assign(socket, :recording, recording)}
    else
      {:noreply, socket}
    end
  end

  def handle_event("send_chat", %{"body" => body}, socket) do
    case socket.assigns.current_scope && socket.assigns.current_scope.user do
      nil ->
        {:noreply, push_navigate(socket, to: ~p"/users/log-in")}

      _user ->
        body = String.trim(body)

        if body != "" do
          message = %{display_name: socket.assigns.viewer_profile.display_name, body: body}

          Phoenix.PubSub.broadcast(
            Khenes.PubSub,
            "gathering:#{socket.assigns.gathering.id}",
            {:chat_message, message}
          )
        end

        {:noreply, assign(socket, :chat_draft, "")}
    end
  end

  # ── PubSub ────────────────────────────────────────────────────────────

  @impl true
  def handle_info(%Phoenix.Socket.Broadcast{event: "presence_diff"}, socket) do
    count = "gathering:#{socket.assigns.gathering.id}" |> Presence.list() |> map_size()
    {:noreply, assign(socket, :listener_count, count)}
  end

  def handle_info({:segment, seq}, socket) do
    {:noreply, assign(socket, :head_sequence, seq)}
  end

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
    {:noreply, assign_transcript(socket, socket.assigns.gathering.id)}
  end

  def handle_info({:recording_ready, _id, url}, socket) do
    {:noreply,
     socket
     |> assign(:recording, nil)
     |> assign(:download_url, url)
     |> put_flash(:info, "Your recording is ready")}
  end

  def handle_info({:recording_failed, _id}, socket) do
    {:noreply,
     socket
     |> assign(:recording, nil)
     |> put_flash(:error, "Recording failed. Please try again.")}
  end

  def handle_info({:gathering_live, _id}, socket) do
    {:noreply,
     socket
     |> assign(:gathering, %{socket.assigns.gathering | status: :live})
     |> put_flash(:info, "This Gathering just went live")}
  end

  def handle_info({:gathering_ended, _id}, socket) do
    {:noreply, put_flash(socket, :info, "This Gathering has ended")}
  end

  def handle_info(_msg, socket), do: {:noreply, socket}

  defp recording_elapsed_s(%{start_seq: start_seq}, head_sequence) do
    max(head_sequence - start_seq, 0) * @segment_duration_s
  end

  # Loads whichever transcript currently exists for a Gathering (final if
  # Khenes.Workers.ArchiveGathering already ran, live captions otherwise —
  # see Khenes.Transcripts.list_for_gathering/2), reversed to newest-first
  # to match the `flex-col-reverse` convention chat_panel/transcript_panel
  # both rely on for auto-anchored scrolling.
  defp assign_transcript(socket, gathering_id) do
    segments = Transcripts.list_for_gathering(gathering_id)

    socket
    |> assign(
      :transcript_segments,
      segments |> Enum.take(-@max_transcript_segments) |> Enum.reverse()
    )
    |> assign(:transcript_finalized, Transcripts.finalized?(gathering_id))
  end

  # ── Render ────────────────────────────────────────────────────────────

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} active={:live}>
      <div class="mx-auto max-w-2xl space-y-6">
        <.link navigate={~p"/gatherings"} class="link inline-flex items-center gap-1.5 text-sm">
          <.icon name="hero-arrow-left" /> All live rooms
        </.link>

        <header class="space-y-3">
          <span :if={@gathering.status == :live} class="live">Live broadcast</span>
          <h1 class="title">{@gathering.title}</h1>
          <div class="flex items-center gap-3">
            <.avatar
              avatar_url={@gathering.user.profile.avatar_url}
              display_name={@gathering.user.profile.display_name}
              size="size-10"
            />
            <p class="flex-1 min-w-0">
              <span class="block font-semibold truncate">{@gathering.user.profile.display_name}</span>
              <span class="meta">{@listener_count} listening</span>
            </p>
          </div>
        </header>

        <div class="border-y border-rule py-5 space-y-4">
          <audio
            :if={@gathering.status == :live}
            id="player"
            phx-hook="HlsPlayer"
            phx-update="ignore"
            data-manifest={@manifest_url}
            controls
            autoplay
            class="w-full h-11"
          />
          <p :if={@gathering.status != :live} class="text-ink-2">
            This Gathering isn't live right now.
          </p>

          <div class="flex flex-wrap items-center gap-2">
            <%= if @recording do %>
              <button phx-click="stop_recording" class="btn btn-primary btn-sm">
                <.icon name="hero-stop-solid" /> Stop &amp; download
              </button>
              <span class="live tabular-nums">
                Recording, {recording_elapsed_s(@recording, @head_sequence)}s
              </span>
            <% else %>
              <button phx-click="record" class="btn btn-sm">
                <span class="size-2 rounded-full bg-red"></span> Record from now
              </button>
              <button phx-click="record_from_start" class="btn btn-quiet btn-sm">
                <.icon name="hero-arrow-uturn-left" /> Record from the beginning
              </button>
            <% end %>

            <a :if={@download_url} href={@download_url} class="btn btn-primary btn-sm" download>
              <.icon name="hero-arrow-down-tray" /> Download your recording
            </a>
          </div>
        </div>

        <.transcript_panel
          segments={@transcript_segments}
          gathering_id={@gathering.id}
          finalized={@transcript_finalized}
        />

        <.chat_panel messages={@chat_messages} draft={@chat_draft} />
      </div>
    </Layouts.app>
    """
  end
end
