defmodule KhenesWeb.GatheringLive.Show do
  @moduledoc """
  A room, for the people in it: the sound, who is here, what is being said, and
  hearts and torches that everyone sees rise.

  One page for the whole life of a Gathering. While it is only planned it says
  when, and people ask to be reminded. Someone who comes early waits here and it
  starts by itself; when it ends the player gives way to how it went and, a little
  later, to the recording.

  The sound is the app's one player (`assets/js/player`), so it carries on in the
  dock when someone leaves this page. People, chat, reactions and captions come
  from `KhenesWeb.GatheringLive.Room`, shared with the host's studio.
  """

  use KhenesWeb, :live_view

  alias Khenes.{Gatherings, Media, Plans, Posts, Recordings, Social}
  alias Khenes.Gatherings.{Clock, Gathering}
  alias Khenes.Media.Transcription
  alias KhenesWeb.GatheringLive.Room
  alias KhenesWeb.Visitor

  @segment_ms 4_000

  # A listener is about ten seconds behind the host. This is how long the player
  # stays after the end when the browser never says it has heard everything.
  @last_words_ms 30_000

  # From this long before a planned start the page is a waiting room, with the
  # chat open and a player to wait with. Before that it is an invitation.
  @doors_s 60 * 60

  @impl true
  def mount(%{"id" => id}, session, socket) do
    gathering = Gatherings.get!(id)
    scope = socket.assigns.current_scope
    user = scope && scope.user
    ended? = gathering.status in [:ended, :cancelled, :missed]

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
       page_description: description(gathering),
       page_image: gathering.user.profile.avatar_url,
       gathering: gathering,
       user: user,
       mine?: mine?,
       # Whoever was here when it ended can finish their conversation.
       talking?: not ended? and doors_open?(gathering),
       last_words?: false,
       clinging?: user != nil and Social.clinging?(user.id, gathering.user_id),
       can_caption?: Transcription.available?(),
       recording: user && Recordings.latest_for(user.id, gathering.id),
       head_sequence: Media.current_sequence(gathering.id)
     )
     |> assign_outcome()
     |> assign_plan()
     |> open_doors()}
  end

  # What a link to it says where it is shared. Nobody's own clock is known there,
  # so it is the host's, by name.
  defp description(%{status: :scheduled, local_time: local, time_zone: zone} = gathering)
       when local != nil do
    "Live with #{gathering.user.profile.display_name} on " <>
      Calendar.strftime(local, "%A %-d %B at %-I:%M %p") <> ", #{Clock.place(zone)} time."
  end

  defp description(gathering), do: "Live with #{gathering.user.profile.display_name} on Khenes."

  defp doors_open?(%{scheduled_for: nil}), do: true
  defp doors_open?(%{status: status}) when status != :scheduled, do: true
  defp doors_open?(gathering), do: until_doors(gathering) <= 0

  defp until_doors(gathering),
    do: DateTime.diff(gathering.scheduled_for, DateTime.utc_now()) - @doors_s

  # A page that is left open turns into the waiting room by itself.
  defp open_doors(%{assigns: %{gathering: gathering, talking?: talking?}} = socket) do
    if connected?(socket) and not talking? and Gathering.planned?(gathering) do
      wait = gathering |> until_doors() |> max(0) |> min(86_400)
      Process.send_after(self(), :doors, (wait + 1) * 1000)
    end

    socket
  end

  # Who is going, while it is still to come, and the next time of one that
  # repeats, once this one is not.
  defp assign_plan(%{assigns: %{gathering: gathering, user: user}} = socket) do
    planned? = Gathering.planned?(gathering)
    next = if not planned?, do: Plans.next_of(gathering)
    ids = [gathering.id | if(next, do: [next.id], else: [])]
    going = Plans.going(ids, user && user.id)

    assign(socket,
      planned?: planned?,
      going: going[gathering.id],
      goers: if(planned?, do: Plans.who_is_going(gathering.id), else: []),
      next: next,
      next_going: next && going[next.id]
    )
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
      assign(socket, :clinging?, Social.toggle_cling(user.id, host_id))
    end)
  end

  # For this one, or for the next time of the same.
  def handle_event("remind", %{"id" => id}, socket) do
    signed_in(socket, fn user ->
      with {:ok, id} <- Ecto.UUID.cast(id), do: Plans.toggle_reminder(id, {:user, user.id})
      assign_plan(socket)
    end)
  end

  def handle_event("call_off", params, %{assigns: %{mine?: true}} = socket) do
    which = if params["which"] == "this", do: :this, else: :all
    Plans.call_off(socket.assigns.gathering, which)
    {:noreply, reload(socket, socket.assigns.gathering.id)}
  end

  def handle_event("call_off", _params, socket), do: {:noreply, socket}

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

  def handle_info({:gathering_live, id}, socket),
    do: {:noreply, socket |> reload(id) |> assign(:talking?, true)}

  def handle_info({news, id}, socket) when news in [:gathering_moved, :gathering_cancelled],
    do: {:noreply, socket |> reload(id) |> talk()}

  def handle_info(:doors, socket), do: {:noreply, talk(socket)}

  def handle_info({:going, _id, count}, socket),
    do: {:noreply, update(socket, :going, &%{&1 | count: count})}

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

  # Whether the room is open for talking, now that its time may have changed.
  defp talk(%{assigns: %{gathering: gathering}} = socket) do
    waiting? = Gathering.planned?(gathering) and doors_open?(gathering)
    socket |> assign(:talking?, socket.assigns.talking? or waiting?) |> open_doors()
  end

  defp reload(socket, id) do
    user = socket.assigns.user

    socket
    |> assign(
      gathering: Gatherings.get!(id),
      recording: user && Recordings.latest_for(user.id, id)
    )
    |> assign_outcome()
    |> assign_plan()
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
                <% :scheduled when @planned? -> %>
                  <.moment at={@gathering.scheduled_for} class="font-semibold text-red" />
                  <.moment
                    at={@gathering.scheduled_for}
                    as={:until}
                    class="text-ink-2 tabular-nums"
                  />
                <% :scheduled -> %>
                  <span class="font-semibold text-ink-2">Not on the air yet</span>
                  <span :if={@room.count > 1} id="crowd" class="text-ink-2 tabular-nums">
                    <span data-count>{@room.count}</span> waiting
                  </span>
                <% :ended -> %>
                  <span class="font-semibold text-ink-2">Ended</span>
                <% :cancelled -> %>
                  <span class="font-semibold text-ink-2">Called off</span>
                <% :missed -> %>
                  <span class="font-semibold text-ink-2">It didn't happen</span>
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
              {if @planned?, do: plan(assigns)}
              {if @talking? and !@mine?, do: waiting(assigns)}
            <% status when status in [:cancelled, :missed] -> %>
              {off(assigns)}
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
      <.dialog :if={@mine? and @planned?} id="call-off" title="Call it off?">
        <p class="text-ink-2 leading-relaxed">
          <%= if @going.count > 0 do %>
            {@going.count} {plural(@going.count, "person", "people")} asked to be reminded. They are told that it is off.
          <% else %>
            It stays in the feed, marked as called off.
          <% end %>
        </p>
        <div class="flex flex-wrap justify-end gap-2 pt-6">
          <button type="button" data-dialog-close class="btn">Keep it</button>
          <button
            :if={@gathering.repeats}
            type="button"
            id="call-off-this"
            data-dialog-close
            phx-click="call_off"
            phx-value-which="this"
            class="btn"
          >
            Only this time
          </button>
          <button
            type="button"
            id="call-off-all"
            data-dialog-close
            phx-click="call_off"
            phx-value-which="all"
            class="btn btn-primary"
          >
            {if @gathering.repeats, do: "This and all after it", else: "Call it off"}
          </button>
        </div>
      </.dialog>
    </Layouts.app>
    """
  end

  # An invitation, and for its host the way in.
  defp plan(assigns) do
    ~H"""
    <div id="plan" class="mt-8 border-y border-rule py-8">
      <.words
        :if={@gathering.note not in [nil, ""]}
        text={@gathering.note}
        class="mb-6 max-w-prose leading-relaxed"
      />
      <p :if={@gathering.repeats} id="repeats" class="mb-6 text-sm text-ink-2">
        {repeats(@gathering.repeats)}, at the same time.
      </p>

      <div class="flex flex-wrap items-center gap-2">
        <%= if @mine? do %>
          <.link
            id="open-studio"
            navigate={~p"/gatherings/new?#{[plan: @gathering.id]}"}
            class="btn btn-primary"
          >
            <.icon name="hero-microphone" /> Open the studio
          </.link>
          <.link
            id="edit-plan"
            navigate={~p"/gatherings/new?#{[plan: @gathering.id, edit: 1]}"}
            class="btn"
          >
            Change
          </.link>
          <button type="button" id="ask-call-off" data-dialog-open="call-off" class="btn btn-quiet">
            Call it off
          </button>
        <% else %>
          <.remind_button
            id="remind"
            gathering={@gathering}
            reminded?={@going.mine?}
            member?={@user != nil}
            size=""
          />
          <.calendar_menu gathering={@gathering} />
        <% end %>
        <.share_button
          path={~p"/gatherings/#{@gathering.id}"}
          title={"#{@gathering.title}, live on Khenes"}
          class="btn"
        />
      </div>
      <div class="mt-5"><.going people={@goers} count={@going.count} /></div>
      <p :if={@mine? and @going.count == 0} class="mt-5 text-sm text-ink-2 max-w-prose">
        Your clingers have been told. Share the link too: anyone can ask to be reminded, without an
        account.
      </p>
    </div>
    """
  end

  # Something to press now, because a phone lets a page start sound only after
  # that, and stops a page that is silent once it is locked.
  defp waiting(assigns) do
    ~H"""
    <.playable
      of={@gathering}
      id="waiting"
      data-stage
      class={["border-b border-rule py-8", !@planned? && "mt-8 border-t"]}
    >
      <div class="flex items-center gap-6">
        <.play_button title="the waiting room" size={:lg} />
        <div class="min-w-0">
          <p class="heading">
            <span class="state-idle state-paused state-failed">Wait here, and it starts by itself.</span>
            <span class="state-loading state-playing">You're in. It starts by itself.</span>
          </p>
          <p class="mt-1 text-ink-2 leading-relaxed">
            <span class="state-idle state-paused state-failed">
              Press play and you can lock your phone. You hear a quiet tone until {@gathering.user.profile.display_name} is live.
            </span>
            <span class="state-loading state-playing">
              Lock your phone if you like. The quiet tone gives way to {@gathering.user.profile.display_name}'s voice.
            </span>
          </p>
        </div>
      </div>
    </.playable>
    """
  end

  # It was called off, or its host never came.
  defp off(assigns) do
    ~H"""
    <div id="off" class="mt-8 border-y border-rule py-8">
      <p class="text-ink-2 leading-relaxed">
        {if @gathering.status == :cancelled,
          do: "#{@gathering.user.profile.display_name} called this one off.",
          else: "#{@gathering.user.profile.display_name} did not go live this time."}
      </p>
      {next(assigns)}
    </div>
    """
  end

  defp next(assigns) do
    ~H"""
    <div :if={@next} id="next" class="rows mt-6">
      <.plan_row plan={%{gathering: @next, going: @next_going}} viewer={@user} by?={false} />
    </div>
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
        <span class="if-holding">
          The connection dropped. Stay on, it comes back by itself, also with your phone locked.
        </span>
        <span class="state-playing unless-holding">
          You hear it about ten seconds after it is said. It plays on when you lock your phone.
        </span>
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

      <section :if={@next} class="mt-10" aria-labelledby="next-title">
        <h2 id="next-title" class="heading">The next one</h2>
        {next(assigns)}
      </section>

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
