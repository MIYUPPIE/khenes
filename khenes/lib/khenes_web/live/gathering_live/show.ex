defmodule KhenesWeb.GatheringLive.Show do
  @moduledoc """
  A room, for the people in it: the sound, who is here, what is being said, and
  hearts and torches that everyone sees rise.

  One page for the whole life of a Gathering. Someone who comes early waits here
  and it starts by itself; when it ends the player gives way to how it went and,
  a little later, to the recording.

  The sound is the app's one player (`assets/js/player`), so it carries on in the
  dock when someone leaves this page. People, chat, reactions and captions come
  from `KhenesWeb.GatheringLive.Room`, shared with the host's studio.
  """

  use KhenesWeb, :live_view

  alias Khenes.{Gatherings, Media, Posts, Recordings, Social}
  alias Khenes.Media.Transcription
  alias KhenesWeb.GatheringLive.Room
  alias KhenesWeb.Visitor

  @segment_ms 4_000

  # A listener is about ten seconds behind the host. This is how long the player
  # stays after the end when the browser never says it has heard everything.
  @last_words_ms 30_000

  @impl true
  def mount(%{"id" => id}, session, socket) do
    gathering = Gatherings.get!(id)
    scope = socket.assigns.current_scope
    user = scope && scope.user
    ended? = gathering.status == :ended

    if connected?(socket) do
      Phoenix.PubSub.subscribe(Khenes.PubSub, "gathering:#{gathering.id}:segments")
      if user, do: Phoenix.PubSub.subscribe(Khenes.PubSub, "user:#{user.id}:recordings")
    end

    mine? = user != nil and user.id == gathering.user_id

    role =
      cond do
        ended? -> :reader
        mine? -> :host
        true -> :listener
      end

    {:ok,
     socket
     |> Room.enter(gathering, person: Visitor.person(scope, session), as: role)
     |> assign(
       page_title: gathering.title,
       gathering: gathering,
       user: user,
       mine?: mine?,
       # Whoever was here when it ended can finish their conversation.
       talking?: not ended?,
       last_words?: false,
       clinging?: user != nil and Social.clinging?(user.id, gathering.user_id),
       can_caption?: Transcription.available?(),
       recording: user && Recordings.latest_for(user.id, gathering.id),
       head_sequence: Media.current_sequence(gathering.id)
     )
     |> assign_outcome()}
  end

  # What is left of a room once it is over.
  defp assign_outcome(%{assigns: %{gathering: %{status: :ended, id: id}}} = socket),
    do: assign(socket, replay: Posts.replay_of(id), recorded?: Media.recorded?(id))

  defp assign_outcome(socket), do: assign(socket, replay: nil, recorded?: false)

  # ── Events ────────────────────────────────────────────────────────────

  @impl true
  def handle_event("cling", _params, socket) do
    signed_in(socket, fn user ->
      host_id = socket.assigns.gathering.user_id

      if socket.assigns.clinging?,
        do: Social.uncling(user.id, host_id),
        else: Social.cling(user.id, host_id)

      assign(socket, :clinging?, Social.clinging?(user.id, host_id))
    end)
  end

  # The browser has played the room to its end (RoomStage in hooks/index.js).
  def handle_event("heard_out", _params, socket),
    do: {:noreply, assign(socket, :last_words?, false)}

  def handle_event("record", _params, socket) do
    signed_in(socket, fn user ->
      {:ok, recording} = Recordings.start_recording(user.id, socket.assigns.gathering.id)
      assign(socket, :recording, recording)
    end)
  end

  def handle_event("record_from_start", _params, socket) do
    signed_in(socket, fn user ->
      {:ok, recording} = Recordings.record_from_start(user.id, socket.assigns.gathering.id)
      assign(socket, :recording, recording)
    end)
  end

  def handle_event("stop_recording", _params, socket) do
    case socket.assigns.recording do
      %{status: :recording} = recording ->
        {:ok, recording} = Recordings.stop_recording(recording)
        {:noreply, assign(socket, :recording, recording)}

      _ ->
        {:noreply, socket}
    end
  end

  defp signed_in(%{assigns: %{user: nil}} = socket, _fun),
    do: {:noreply, push_navigate(socket, to: ~p"/users/log-in")}

  defp signed_in(%{assigns: %{user: user}}, fun), do: {:noreply, fun.(user)}

  # ── What happens to the room ──────────────────────────────────────────

  @impl true
  def handle_info({:segment, seq}, socket), do: {:noreply, assign(socket, :head_sequence, seq)}

  # Someone may be making copies of more than one Gathering.
  def handle_info({:recording_ready, id, _url}, %{assigns: %{recording: %{id: id}}} = socket) do
    {:noreply,
     socket
     |> assign(:recording, Recordings.get!(id))
     |> put_flash(:info, "Your copy is ready to download.")}
  end

  def handle_info({:recording_failed, id}, %{assigns: %{recording: %{id: id}}} = socket) do
    {:noreply,
     socket
     |> assign(:recording, nil)
     |> put_flash(:error, "That copy didn't work. Please try again.")}
  end

  def handle_info({:gathering_live, id}, socket), do: {:noreply, reload(socket, id)}

  def handle_info({:gathering_ended, id}, socket) do
    was_live? = socket.assigns.gathering.status == :live
    if was_live?, do: Process.send_after(self(), :heard_out, @last_words_ms)
    {:noreply, socket |> reload(id) |> assign(:last_words?, was_live?)}
  end

  def handle_info(:heard_out, socket), do: {:noreply, assign(socket, :last_words?, false)}

  def handle_info({:gathering_renamed, title}, socket) do
    {:noreply,
     assign(socket, page_title: title, gathering: %{socket.assigns.gathering | title: title})}
  end

  def handle_info({:replay_ready, _id, post_id}, socket),
    do: {:noreply, assign(socket, :replay, Posts.get_post!(post_id))}

  def handle_info(_message, socket), do: {:noreply, socket}

  defp reload(socket, id) do
    user = socket.assigns.user

    socket
    |> assign(
      gathering: Gatherings.get!(id),
      recording: user && Recordings.latest_for(user.id, id)
    )
    |> assign_outcome()
  end

  # ── Render ────────────────────────────────────────────────────────────

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} active={:live}>
      <div
        id="room"
        phx-hook="RoomStage"
        class={[
          "grid gap-x-14 gap-y-10 items-start",
          if(@talking?, do: "lg:grid-cols-[minmax(0,1fr)_22rem]", else: "max-w-3xl mx-auto")
        ]}
      >
        <div class="min-w-0">
          <.link
            navigate={~p"/gatherings"}
            class="meta inline-flex items-center gap-1.5 hover:text-ink"
          >
            <.icon name="hero-arrow-left" /> Live now
          </.link>

          <header class="mt-6">
            <p id="room-status" class="flex items-center gap-4 text-sm min-h-6">
              <%= case @gathering.status do %>
                <% :live -> %>
                  <span class="live">Live</span>
                  <span
                    id="elapsed-timer"
                    phx-hook="Elapsed"
                    phx-update="ignore"
                    data-since={DateTime.to_unix(@gathering.started_at, :millisecond)}
                    class="tabular-nums text-ink-2"
                    title="Time on air"
                  >0:00</span>
                  <span id="crowd" class="text-ink-2 tabular-nums">
                    <span data-count>{@room.count}</span> listening
                  </span>
                <% :scheduled -> %>
                  <span class="font-semibold text-ink-2">Not on the air yet</span>
                  <span :if={@room.count > 1} id="crowd" class="text-ink-2 tabular-nums">
                    <span data-count>{@room.count}</span> waiting
                  </span>
                <% :ended -> %>
                  <span class="font-semibold text-ink-2">Ended</span>
              <% end %>
            </p>
            <h1 class="title mt-2">{@gathering.title}</h1>
            <div class="mt-5 flex items-center gap-4">
              <.link
                navigate={~p"/profile/#{@gathering.user_id}"}
                class="flex items-center gap-3 min-w-0 group"
              >
                <.avatar
                  avatar_url={@gathering.user.profile.avatar_url}
                  display_name={@gathering.user.profile.display_name}
                  size="size-11"
                />
                <span class="font-semibold truncate group-hover:text-red">
                  {@gathering.user.profile.display_name}
                </span>
              </.link>
              <.cling_button
                :if={!@mine?}
                id="cling-host"
                user_id={@gathering.user_id}
                clinging?={@clinging?}
              />
            </div>
          </header>

          <%= case @gathering.status do %>
            <% :live -> %>
              {stage(assigns)}
            <% :scheduled -> %>
              <div id="waiting" class="mt-8 border-y border-rule py-8">
                <p class="heading">It hasn't started.</p>
                <p class="mt-1 text-ink-2 leading-relaxed">
                  Leave this page open. The sound starts by itself the moment {@gathering.user.profile.display_name} goes live.
                </p>
              </div>
            <% :ended when @last_words? -> %>
              {stage(assigns)}
            <% :ended -> %>
              {outcome(assigns)}
          <% end %>

          <section
            :if={@segments != [] or (@can_caption? and @gathering.status == :live)}
            class="mt-10"
            aria-labelledby="captions-title"
          >
            <div class="flex items-baseline justify-between gap-4 pb-3">
              <h2 id="captions-title" class="heading">
                {if @finalized?, do: "Transcript", else: "Captions"}
              </h2>
              <span :if={!@finalized? and @segments != []} class="meta">
                Written as it is said, so expect a few mistakes
              </span>
            </div>
            <.transcript
              segments={@segments}
              gathering_id={@gathering.id}
              finalized?={@finalized?}
              class="well h-56"
            />
          </section>
        </div>

        <section
          :if={@talking?}
          class="lg:sticky lg:top-[calc(var(--masthead)+2.5rem)] min-w-0"
          aria-labelledby="chat-title"
        >
          <div class="flex items-center justify-between gap-4 min-h-9">
            <h2 id="chat-title" class="heading">Room chat</h2>
            <.faces people={@room.people} most={5} />
          </div>
          <div class="mt-3 pt-4 border-t border-rule">
            <.chat_panel
              messages={@streams.chat}
              can_talk?={@user != nil}
              class="h-72 lg:h-[calc(100dvh-var(--masthead)-var(--floor)-14rem)] lg:min-h-64"
            />
          </div>
        </section>
      </div>
    </Layouts.app>
    """
  end

  defp stage(assigns) do
    ~H"""
    <.playable
      of={@gathering}
      id="stage"
      data-stage
      data-enter={!@mine? && !@last_words?}
      data-last-words={@last_words?}
      class="mt-8 border-y border-rule py-8"
    >
      <div class="flex items-center gap-6">
        <.play_button title={@gathering.title} size={:lg} />
        <div class="bars flex-1 min-w-0" aria-hidden="true">
          <span :for={_ <- 1..32} data-bar></span>
        </div>
      </div>

      <p :if={@last_words?} id="last-words" class="mt-5 text-sm text-ink-2 min-h-5" role="status">
        {@gathering.user.profile.display_name} has finished. You're hearing the last words.
      </p>
      <p
        :if={!@last_words? and @room.host_away?}
        id="host-away"
        class="mt-5 text-sm font-semibold min-h-5"
        role="status"
      >
        {@gathering.user.profile.display_name}'s connection dropped. Stay here, it picks up where it left off.
      </p>
      <p
        :if={!@last_words? and !@room.host_away?}
        class="mt-5 text-sm text-ink-2 min-h-5"
        aria-live="polite"
      >
        <span :if={@mine?} class="state-idle">
          This is your own room. Put headphones on before you play it, or it will echo.
        </span>
        <span :if={!@mine?} class="state-idle">Press play to listen.</span>
        <span class="state-loading">Tuning in…</span>
        <span class="state-playing">You hear it about ten seconds after it is said.</span>
        <span class="state-paused">Paused. Press play to come back to what is being said now.</span>
        <span class="state-failed">
          The sound isn't coming through. Check your connection and press play again.
        </span>
        <button type="button" data-catch-up class="if-behind link ml-2">Back to live</button>
      </p>

      <div
        :if={!@last_words?}
        class="relative mt-6 grid grid-cols-2 sm:flex sm:flex-wrap items-center gap-2"
      >
        <div
          id="air"
          data-air
          phx-update="ignore"
          class="absolute left-0 bottom-full w-48 h-0"
          aria-hidden="true"
        >
        </div>
        <button type="button" id="tap-heart" data-tap="heart" class="btn" aria-label="Send a heart">
          <.icon name="hero-heart-solid" class="size-4.5 text-red" />
          <span data-count class="tabular-nums">{@room.hearts}</span>
        </button>
        <button type="button" id="tap-torch" data-tap="torch" class="btn" aria-label="Send a torch">
          <.icon name="hero-fire-solid" class="size-4.5 text-red" />
          <span data-count class="tabular-nums">{@room.torches}</span>
        </button>
        <.share_button
          path={~p"/gatherings/#{@gathering.id}"}
          title={@gathering.title}
          class="btn"
        />
        {recorder(assigns)}
        <.copy_state recording={@recording} />
      </div>
    </.playable>
    """
  end

  defp recorder(assigns) do
    ~H"""
    <%= case @recording do %>
      <% %{status: :processing} -> %>
      <% %{status: :recording} -> %>
        <button type="button" id="stop-recording" phx-click="stop_recording" class="btn">
          <.icon name="hero-stop-solid" /> Stop and download
        </button>
        <span id="recording-time" class="live tabular-nums">
          Recording, {format_duration(recorded_ms(@recording, @head_sequence))}
        </span>
      <% _none_or_ready -> %>
        <details id="record-menu" data-menu>
          <summary class="btn w-full"><.icon name="hero-arrow-down-tray" /> Keep a copy</summary>
          <div class="menu left-0 right-auto!">
            <button type="button" phx-click="record" class="menu-item" data-menu-close>
              Record from now
            </button>
            <button type="button" phx-click="record_from_start" class="menu-item" data-menu-close>
              Record from the beginning
            </button>
          </div>
        </details>
    <% end %>
    """
  end

  attr :recording, :map, required: true

  defp copy_state(assigns) do
    ~H"""
    <span :if={@recording && @recording.status == :processing} id="copy-pending" class="meta">
      Preparing your copy…
    </span>
    <a
      :if={@recording && @recording.status == :ready}
      id="download-recording"
      href={@recording.download_url}
      class="btn btn-primary"
      download
    >
      <.icon name="hero-arrow-down-tray" /> Download your copy
    </a>
    """
  end

  defp recorded_ms(%{start_seq: start_seq}, head), do: max(head - start_seq, 0) * @segment_ms

  defp outcome(assigns) do
    assigns = assign(assigns, :host, assigns.gathering.user.profile.display_name)

    ~H"""
    <div id="ended" class="mt-8">
      <.tally gathering={@gathering} />

      <div class="mt-8">
        <%= cond do %>
          <% @replay -> %>
            <h2 class="heading">Hear it again</h2>
            <.playable
              of={@replay}
              id="replay"
              data-stage
              class="panel mt-4 flex items-center gap-4"
            >
              <.play_button title={@gathering.title} />
              <div class="flex-1 min-w-0">
                <.waveform
                  :if={@replay.waveform}
                  id="replay-wave"
                  bars={@replay.waveform}
                  duration_ms={@replay.duration_ms}
                />
                <.progress_line :if={!@replay.waveform} duration_ms={@replay.duration_ms} />
              </div>
              <span
                class="meta tabular-nums shrink-0"
                data-time
                data-idle={format_duration(@replay.duration_ms)}
              >{format_duration(@replay.duration_ms)}</span>
            </.playable>
            <.link
              navigate={~p"/posts/#{@replay.id}"}
              class="link mt-4 inline-flex items-center gap-1.5 text-sm"
            >
              Comments and reactions <.icon name="hero-arrow-right" />
            </.link>
          <% @recorded? -> %>
            <h2 class="heading">The recording is being prepared</h2>
            <p class="mt-1 text-ink-2">It appears here by itself, usually within a few minutes.</p>
          <% true -> %>
            <p class="text-ink-2">No sound was kept from this one.</p>
        <% end %>
        <p :if={@recording} class="mt-4"><.copy_state recording={@recording} /></p>
      </div>

      <p :if={!@mine? and !@clinging?} class="note mt-8">
        <%= if @user do %>
          Cling to {@host} and you'll know the moment they are live again.
        <% else %>
          <.link navigate={~p"/users/register"} class="link">Create an account</.link>
          and cling to {@host} to know the moment they are live again.
        <% end %>
      </p>
    </div>
    """
  end
end
