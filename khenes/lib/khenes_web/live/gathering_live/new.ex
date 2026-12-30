defmodule KhenesWeb.GatheringLive.New do
  @moduledoc """
  Going live, as three screens on one page:

    * `:setup`: name the Gathering and see what people will see.
    * `:studio`: check your sound, go on the air, run the room. The panels are
      in `KhenesWeb.StudioComponents`.
    * `:summary`: how it went, and where the recording is.

  Anyone with a room already open lands straight in its studio. An encoder like
  OBS is connected to the server and not to this page, so a host who reloads
  (or loses) the tab has to get back to the same room and its controls, never to
  a blank form that would open a second one.

  A broadcast from the microphone belongs to the browser tab
  (`assets/js/broadcast/session.js`). It survives moving around the app and
  ends only when the tab closes, so this page never has to hold the host here.
  """

  use KhenesWeb, :live_view

  # Behind a login, also when someone arrives here from another page without a
  # full load (see the note in router.ex).
  on_mount {KhenesWeb.UserAuth, :require_authenticated}

  import KhenesWeb.StudioComponents

  alias Khenes.Gatherings
  alias Khenes.{Media, Posts, Social}
  alias Khenes.Media.Audio.Presets
  alias Khenes.Media.{AudioEffects, GatheringPipeline, Transcription}
  alias KhenesWeb.{BroadcastChannel, Visitor}
  alias KhenesWeb.GatheringLive.Room

  @impl true
  def mount(_params, session, socket) do
    scope = socket.assigns.current_scope

    socket =
      assign(socket,
        user: scope.user,
        host: Visitor.person(scope, session),
        clingers: Social.clinger_count(scope.user.id)
      )

    cond do
      gathering = Gatherings.get_active_for_user(scope.user.id) ->
        # The server may have gone down under it. Then it is over, and they see
        # how it went.
        if connected?(socket) and GatheringPipeline.end_if_abandoned(gathering),
          do: {:ok, look_back(socket, gathering)},
          else: {:ok, studio(socket, gathering)}

      gathering = ended_while_away(socket) ->
        {:ok, look_back(socket, gathering)}

      true ->
        {:ok, setup(socket, "")}
    end
  end

  # The page reconnected after the host was offline so long that their room
  # closed. They get to see how it went, not an empty form.
  defp ended_while_away(socket) do
    with true <- connected?(socket) and get_connect_params(socket)["_mounts"] > 0,
         [%{ended_at: ended_at} = last] <- Gatherings.history(socket.assigns.user.id, 1),
         true <- DateTime.diff(DateTime.utc_now(), ended_at, :minute) < 15 do
      last
    else
      _ -> nil
    end
  end

  defp look_back(socket, gathering) do
    socket
    |> Room.enter(gathering, person: socket.assigns.host, as: :reader)
    |> assign(:gathering, gathering)
    |> summary()
    |> assign(:cut_off?, true)
  end

  # ── The three screens ─────────────────────────────────────────────────

  defp setup(socket, title) do
    socket
    |> assign(
      screen: :setup,
      page_title: "Go live",
      gathering: nil,
      history: Gatherings.history(socket.assigns.user.id)
    )
    |> put_title(title)
  end

  defp studio(socket, gathering) do
    user = socket.assigns.user

    socket
    |> Room.enter(gathering, person: socket.assigns.host, as: :host)
    |> assign(
      screen: :studio,
      ending?: false,
      token: BroadcastChannel.broadcast_token(gathering, user),
      sound: AudioEffects.get_params(user.id),
      can_caption?: Transcription.available?(),
      captions?: true
    )
    |> put_gathering(gathering)
  end

  defp summary(socket) do
    gathering = Gatherings.get!(socket.assigns.gathering.id)
    began = gathering.started_at || gathering.inserted_at

    socket
    |> put_gathering(gathering)
    |> assign(
      screen: :summary,
      cut_off?: false,
      page_title: "Off air",
      new_clingers: Social.clinger_count_since(socket.assigns.user.id, began),
      recorded?: Media.recorded?(gathering.id),
      replay: Posts.replay_of(gathering.id)
    )
  end

  defp put_gathering(socket, gathering) do
    live? = gathering.status == :live

    socket
    |> assign(
      gathering: gathering,
      live?: live?,
      page_title: if(live?, do: "On air: #{gathering.title}", else: "Studio")
    )
    |> put_title(gathering.title)
  end

  defp put_title(socket, title),
    do: assign(socket, :form, to_form(%{"title" => title}, as: :gathering))

  # ── What the host does ────────────────────────────────────────────────

  @impl true
  def handle_event("preview", %{"gathering" => %{"title" => title}}, socket),
    do: {:noreply, put_title(socket, title)}

  def handle_event("use_title", %{"title" => title}, socket),
    do: {:noreply, put_title(socket, title)}

  def handle_event("create", %{"gathering" => %{"title" => title}}, socket) do
    case Gatherings.create_gathering(socket.assigns.user.id, %{"title" => String.trim(title)}) do
      {:ok, gathering} ->
        {:noreply, studio(socket, gathering)}

      {:error, changeset} ->
        {:noreply, assign(socket, :form, to_form(%{changeset | action: :insert}, as: :gathering))}
    end
  end

  def handle_event("rename", %{"gathering" => %{"title" => title}}, socket) do
    gathering = socket.assigns.gathering

    case Gatherings.rename(gathering, String.trim(title)) do
      {:ok, renamed} -> {:noreply, put_gathering(socket, renamed)}
      # A title is not something to argue about while on the air: keep the old one.
      {:error, _changeset} -> {:noreply, put_gathering(socket, gathering)}
    end
  end

  def handle_event("discard", _params, socket) do
    gathering = socket.assigns.gathering

    case Gatherings.discard(gathering) do
      :ok -> {:noreply, socket |> Room.leave(gathering) |> setup(gathering.title)}
      # It went live in the meantime; the page is about to say so.
      {:error, :used} -> {:noreply, socket}
    end
  end

  # Works however the sound is coming in, and from any of the host's tabs. The
  # page moves on when the room says it has ended: a few seconds later, when the
  # last words have been written down.
  def handle_event("stop_broadcast", _params, socket) do
    GatheringPipeline.stop(socket.assigns.gathering.id)
    {:noreply, assign(socket, :ending?, true)}
  end

  def handle_event("again", _params, socket) do
    gathering = socket.assigns.gathering
    {:noreply, socket |> Room.leave(gathering) |> setup(gathering.title)}
  end

  def handle_event("use_preset", %{"id" => id}, socket) do
    case Presets.get(id) do
      nil -> {:noreply, socket}
      preset -> {:noreply, change_sound(socket, preset.params)}
    end
  end

  def handle_event("update_effect", changes, socket),
    do: {:noreply, change_sound(socket, changes)}

  def handle_event("toggle_captions", _params, socket) do
    on? = !socket.assigns.captions?
    Transcription.set_enabled(socket.assigns.gathering.id, on?)
    {:noreply, assign(socket, :captions?, on?)}
  end

  defp change_sound(socket, changes) do
    %{gathering: gathering, user: user} = socket.assigns

    case AudioEffects.update_params(gathering.id, user.id, changes) do
      {:ok, params} -> assign(socket, :sound, params)
      {:error, _changeset} -> socket
    end
  end

  # ── What happens to the room ──────────────────────────────────────────

  @impl true
  def handle_info({:gathering_live, id}, %{assigns: %{gathering: %{id: id}}} = socket),
    do: {:noreply, put_gathering(socket, Gatherings.get!(id))}

  def handle_info({:gathering_ended, id}, %{assigns: %{gathering: %{id: id}}} = socket),
    do: {:noreply, summary(socket)}

  def handle_info({:replay_ready, id, post_id}, %{assigns: %{gathering: %{id: id}}} = socket),
    do: {:noreply, assign(socket, :replay, Posts.get_post!(post_id))}

  # From another of the host's tabs.
  def handle_info({:gathering_renamed, title}, socket),
    do: {:noreply, put_gathering(socket, %{socket.assigns.gathering | title: title})}

  def handle_info(_message, socket), do: {:noreply, socket}

  # ── Render ────────────────────────────────────────────────────────────

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} active={:studio}>
      <:bar :if={@screen == :studio}>
        <.air_bar gathering={@gathering} live?={@live?} ending?={@ending?} room={@room} />
      </:bar>

      <%= case @screen do %>
        <% :setup -> %>
          {setup_screen(assigns)}
        <% :studio -> %>
          {studio_screen(assigns)}
        <% :summary -> %>
          {summary_screen(assigns)}
      <% end %>
    </Layouts.app>
    """
  end

  defp setup_screen(assigns) do
    ~H"""
    <div id="setup" class="grid lg:grid-cols-[minmax(0,1fr)_19rem] gap-x-16 gap-y-12">
      <div>
        <h1 class="heading">Go live</h1>
        <.form
          for={@form}
          id="new-gathering"
          phx-change="preview"
          phx-submit="create"
          class="mt-8 sm:mt-12"
        >
          <.input
            field={@form[:title]}
            label="What are you gathering for?"
            placeholder="Sunday service"
            class="field-title"
            maxlength="200"
            autocomplete="off"
            autofocus
            required
          />
          <div class="mt-10 flex flex-wrap items-center gap-x-5 gap-y-3">
            <button type="submit" class="btn btn-primary btn-lg" phx-disable-with="Opening…">
              Open the studio
            </button>
            <p class="meta">Next you check your sound. Nobody hears you until you go live.</p>
          </div>
        </.form>

        <section :if={@history != []} id="history" class="mt-14" aria-labelledby="history-title">
          <h2 id="history-title" class="heading">Your last Gatherings</h2>
          <ul class="mt-3 border-t border-rule">
            <li
              :for={past <- @history}
              id={"past-#{past.id}"}
              class="flex items-center gap-4 border-b border-rule py-3"
            >
              <.link navigate={~p"/gatherings/#{past.id}"} class="flex-1 min-w-0 group">
                <span class="block truncate font-semibold group-hover:text-red">{past.title}</span>
                <span class="meta tabular-nums">
                  {Calendar.strftime(past.started_at, "%-d %b")}, {format_duration(on_air_ms(past))} on air, {past.listeners} {plural(
                    past.listeners,
                    "listener"
                  )}
                </span>
              </.link>
              <button
                type="button"
                class="btn btn-sm shrink-0"
                phx-click={JS.push("use_title") |> JS.focus(to: "#gathering_title")}
                phx-value-title={past.title}
                aria-label={"Use the title #{past.title} again"}
              >
                Use this title
              </button>
            </li>
          </ul>
        </section>
      </div>

      <aside>
        <h2 class="label">What your people will see</h2>
        <div id="preview" class="panel">
          <span class="live">Live</span>
          <p class={["heading mt-1.5 break-words", blank?(@form) && "text-ink-3"]}>
            {if blank?(@form), do: "Your title", else: @form[:title].value}
          </p>
          <div class="mt-4 flex items-center gap-2.5 text-sm font-medium min-w-0">
            <.avatar avatar_url={@host.avatar_url} display_name={@host.name} size="size-8" />
            <span class="truncate">{@host.name}</span>
          </div>
        </div>
        <p id="reach" class="mt-4 text-sm leading-relaxed text-ink-2">
          <%= if @clingers > 0 do %>
            <strong class="text-ink">{@clingers} {plural(@clingers, "person", "people")}</strong>
            {if @clingers == 1, do: "clings", else: "cling"} to you. {if @clingers == 1,
              do: "They get",
              else: "Each gets"} a notification the moment you go live.
          <% else %>
            Nobody clings to you yet, so share the link once you're in the studio. Anyone can listen
            from it, without an account.
          <% end %>
        </p>
      </aside>
    </div>
    """
  end

  defp blank?(form), do: String.trim(form[:title].value || "") == ""

  defp studio_screen(assigns) do
    ~H"""
    <div id="studio">
      <div class="flex flex-wrap items-start justify-between gap-x-8 gap-y-3 pb-7">
        <.form
          for={@form}
          id="title-form"
          phx-change="rename"
          phx-submit="rename"
          class="flex-1 min-w-64"
        >
          <.input
            field={@form[:title]}
            aria-label="Title. Change it any time."
            class="title w-full bg-transparent border-b border-transparent hover:border-rule-strong focus:border-red focus:outline-none"
            maxlength="200"
            autocomplete="off"
            phx-debounce="blur"
            required
          />
        </.form>
        <a
          id="view-as-listener"
          href={~p"/gatherings/#{@gathering.id}"}
          target="_blank"
          class="btn btn-quiet btn-sm mt-1"
        >
          <.icon name="hero-arrow-top-right-on-square" /> See it as a listener
        </a>
      </div>

      <div class="grid lg:grid-cols-[minmax(0,1fr)_22rem] lg:grid-rows-[auto_auto_1fr] gap-6 items-start">
        <.source_panel gathering={@gathering} token={@token} live?={@live?} />

        <section
          class="panel lg:row-span-3 lg:sticky lg:top-32 flex flex-col"
          aria-labelledby="room-title"
        >
          <div class="flex items-center justify-between gap-4 min-h-9">
            <div>
              <h2 id="room-title" class="heading">Room chat</h2>
              <p id="crowd" class="meta">
                {if @room.count == 0, do: "Nobody here yet", else: "#{@room.count} listening"}
              </p>
            </div>
            <.faces people={@room.people} most={4} />
          </div>
          <div class="mt-4 pt-4 border-t border-rule">
            <.chat_panel messages={@streams.chat} class="h-64 lg:h-[calc(100dvh-27rem)] lg:min-h-64" />
          </div>
          <p :if={@live?} class="meta mt-3">People hear you about ten seconds after you speak.</p>
        </section>

        <.sound_panel params={@sound} />

        <section class="panel" aria-labelledby="captions-title">
          <div class="flex items-start justify-between gap-4">
            <div>
              <h2 id="captions-title" class="heading">Captions</h2>
              <p class="text-sm text-ink-2">
                {if @can_caption?,
                  do: "What you say, written down for people who read along.",
                  else: "Not set up on this server."}
              </p>
            </div>
            <input
              :if={@can_caption?}
              type="checkbox"
              id="captions-switch"
              checked={@captions?}
              phx-click="toggle_captions"
              class="switch mt-1.5"
              aria-label="Live captions"
            />
          </div>
          <div :if={@can_caption? or @segments != []} class="mt-4 pt-4 border-t border-rule">
            <.transcript
              segments={@segments}
              gathering_id={@gathering.id}
              finalized?={@finalized?}
              waiting={
                if @captions?,
                  do: "Captions will appear here once you start talking.",
                  else: "Captions are off."
              }
            />
          </div>
        </section>
      </div>

      <.confirm
        id="end-room"
        title="End this Gathering?"
        event={JS.dispatch("khenes:off-air") |> JS.push("stop_broadcast")}
        yes="End it"
        no="Keep going"
      >
        {if @room.count > 0,
          do: "#{@room.count} #{plural(@room.count, "person is", "people are")} listening. ",
          else: ""}The room closes for everyone, and the recording goes on your profile.
      </.confirm>
    </div>
    """
  end

  defp summary_screen(assigns) do
    ~H"""
    <div id="summary" class="mx-auto max-w-3xl">
      <p class="font-semibold text-ink-2 break-words">{@gathering.title}</p>
      <h1 class="title mt-1">You're off air.</h1>
      <p :if={@cut_off?} id="cut-off" class="mt-3 text-ink-2 leading-relaxed max-w-prose">
        The connection to your room was lost, so it closed. Everything heard until then is kept.
      </p>

      <div class="mt-8">
        <.tally gathering={@gathering}>
          <.figure
            :if={@new_clingers > 0}
            value={@new_clingers}
            label={"new #{plural(@new_clingers, "clinger")}"}
          />
        </.tally>
      </div>

      <section id="recording" class="mt-10">
        <%= cond do %>
          <% @replay -> %>
            <h2 class="heading">Your recording is on your profile</h2>
            <.playable of={@replay} id="summary-replay" class="panel mt-4 flex items-center gap-4">
              <.play_button title={@gathering.title} />
              <div class="flex-1 min-w-0">
                <.waveform
                  :if={@replay.waveform}
                  id="summary-wave"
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
            <div class="mt-4 flex flex-wrap gap-2">
              <.link navigate={~p"/posts/#{@replay.id}"} class="btn btn-sm">Open the post</.link>
              <.share_button path={~p"/posts/#{@replay.id}"} title={@gathering.title} />
            </div>
          <% @recorded? -> %>
            <h2 class="heading">Your recording is being prepared</h2>
            <p class="mt-2 text-ink-2 leading-relaxed max-w-prose">
              It goes on your profile and to the people who cling to you by itself, usually within a
              few minutes. You don't have to wait here.
            </p>
          <% true -> %>
            <h2 class="heading">There was nothing to record</h2>
            <p class="mt-2 text-ink-2 leading-relaxed max-w-prose">
              No sound reached us before the room closed. Check your microphone in the studio and try
              again.
            </p>
        <% end %>
        <.link
          :if={@segments != []}
          href={~p"/gatherings/#{@gathering.id}/transcript.srt"}
          class="link mt-5 inline-flex items-center gap-1.5 text-sm"
        >
          <.icon name="hero-arrow-down-tray" /> Download the transcript (.srt)
        </.link>
      </section>

      <div class="mt-12 pt-6 border-t border-rule flex flex-wrap gap-2">
        <button type="button" id="again" phx-click="again" class="btn btn-primary">Go live again</button>
        <.link navigate={~p"/profile/#{@user.id}"} class="btn">Your profile</.link>
        <.link navigate={~p"/feed"} class="btn btn-quiet">Back to the feed</.link>
      </div>
    </div>
    """
  end
end
