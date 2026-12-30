defmodule KhenesWeb.DockLive do
  @moduledoc """
  What stays on screen while pages change: the player, the strip that tells a
  host they are still on the air, and short messages about other people.

  `root.html.heex` renders it after the page, as a LiveView of its own. Moving
  between pages replaces only the page, so this one, its sound and its
  connection carry on. It is also the browser's line to the server for
  everything that is not about the current page: the unread count, how far
  someone is into a recording, which room they are in, and whether this browser may
  be reached while Khenes is closed (`Khenes.Push`).

  The controls belong to `assets/js/hooks/dock.js`; this module draws them once
  and then only sends and receives.
  """

  use KhenesWeb, :live_view

  on_mount {KhenesWeb.UserAuth, :mount_current_scope}

  import KhenesWeb.StudioComponents, only: [mute_button: 1]

  require Logger

  alias Khenes.{Gatherings, Listening, Notifications, Plans, Push, Rooms}
  alias KhenesWeb.{NotificationText, Visitor}

  @impl true
  def mount(_params, session, socket) do
    scope = socket.assigns.current_scope
    user_id = scope && scope.user.id

    socket =
      assign(socket,
        user_id: user_id,
        person: Visitor.person(scope, session),
        room: nil,
        # This page is from before the last deploy.
        outdated?: connected?(socket) and static_changed?(socket),
        unread: if(user_id, do: Notifications.unread_count(user_id), else: 0)
      )

    socket = if socket.assigns.outdated?, do: push_event(socket, "outdated", %{}), else: socket

    if connected?(socket) && user_id do
      Phoenix.PubSub.subscribe(Khenes.PubSub, "user:#{user_id}:notifications")
      seconds = Map.new(Listening.positions(user_id), fn {id, ms} -> {id, ms / 1000} end)
      {:ok, push_event(socket, "left_at", %{positions: seconds})}
    else
      {:ok, socket}
    end
  end

  # ── From the browser ──────────────────────────────────────────────────

  # The room this tab is hearing or hosting, or none. Being in the dock counts as
  # being in the room, just as having its page open does; the same person is
  # counted once.
  @impl true
  def handle_event("room", %{"id" => id}, socket) do
    socket = leave_room(socket)

    case id && Gatherings.get(id) do
      nil ->
        {:noreply, socket}

      # It ended, or was called off, while this browser was offline.
      %{status: status, title: title} when status in [:ended, :cancelled, :missed] ->
        {:noreply, push_event(socket, "room_over", %{id: id, title: title})}

      gathering ->
        {:noreply, enter_room(socket, gathering)}
    end
  end

  def handle_event("progress", %{"id" => id, "at_ms" => at, "ms" => ms}, socket)
      when is_integer(at) and is_integer(ms) do
    if socket.assigns.user_id, do: Listening.save_progress(socket.assigns.user_id, id, at, ms)
    {:noreply, socket}
  end

  def handle_event("heard_room", %{"ms" => ms}, socket) when is_integer(ms) do
    if socket.assigns.user_id && socket.assigns.room,
      do: Listening.heard(socket.assigns.user_id, ms, :room)

    {:noreply, socket}
  end

  # This browser may be told things while no page is open. It says so again on
  # every visit, which is how it changes hands when someone else signs in.
  def handle_event("push_on", %{"subscription" => subscription}, socket) do
    case Push.subscribe(socket.assigns.user_id, subscription) do
      {:ok, _} ->
        {:reply, %{ok: true}, socket}

      # A push service that is not in the list yet would otherwise go unnoticed.
      {:error, changeset} ->
        host = is_map(subscription) && URI.parse(to_string(subscription["endpoint"])).host

        Logger.warning(
          "Refused a push subscription at #{inspect(host)}: #{inspect(changeset.errors)}"
        )

        {:reply, %{ok: false}, socket}
    end
  end

  def handle_event("push_off", %{"endpoint" => endpoint}, socket) when is_binary(endpoint) do
    Push.unsubscribe(endpoint)
    {:reply, %{ok: true}, socket}
  end

  # A visitor wants to be reminded: of one Gathering, in this browser. (A member's
  # button is answered by the page, see KhenesWeb.ComingUp.)
  def handle_event("remind_here", %{"id" => id, "subscription" => sub, "on" => on?}, socket) do
    with {:ok, id} <- Ecto.UUID.cast(id),
         {:ok, %{id: browser}} <- Push.subscribe(socket.assigns.user_id, sub),
         :ok <-
           if(on?,
             do: Plans.remind(id, {:browser, browser}),
             else: Plans.forget(id, {:browser, browser})
           ) do
      {:reply, %{ok: true}, socket}
    else
      _ -> {:reply, %{ok: false}, socket}
    end
  end

  defp enter_room(socket, gathering) do
    Phoenix.PubSub.subscribe(Khenes.PubSub, "gathering:#{gathering.id}")
    hosting? = gathering.user_id == socket.assigns.user_id

    room =
      if hosting?,
        do: Rooms.snapshot(gathering.id),
        else: Rooms.join(gathering.id, socket.assigns.person)

    socket
    |> assign(:room, %{id: gathering.id, title: gathering.title, hosting?: hosting?})
    |> push_event("listeners", %{count: room.count})
  end

  defp leave_room(%{assigns: %{room: nil}} = socket), do: socket

  defp leave_room(%{assigns: %{room: room}} = socket) do
    Phoenix.PubSub.unsubscribe(Khenes.PubSub, "gathering:#{room.id}")
    unless room.hosting?, do: Rooms.leave(room.id)
    assign(socket, :room, nil)
  end

  # ── From other people ─────────────────────────────────────────────────

  @impl true
  def handle_info({:notification_created, notification}, socket) do
    socket = unread(socket, socket.assigns.unread + 1)

    # Someone going live has its own message, with a way in (below).
    if notification.type == :gathering_live,
      do: {:noreply, socket},
      else: {:noreply, push_event(socket, "toast", toast(notification))}
  end

  def handle_info({:notifications_changed, user_id}, socket),
    do: {:noreply, unread(socket, Notifications.unread_count(user_id))}

  def handle_info({:gathering_live_notification, id, name, title}, socket) do
    {:noreply,
     push_event(socket, "toast", %{
       who: name,
       text: "is live: #{title}",
       icon: "hero-signal",
       href: ~p"/gatherings/#{id}",
       action: "Join",
       stay: 12_000
     })}
  end

  def handle_info({:listeners, %{count: count}}, socket),
    do: {:noreply, push_event(socket, "listeners", %{count: count})}

  def handle_info({news, id}, %{assigns: %{room: %{id: id} = room}} = socket)
      when news in [:gathering_ended, :gathering_cancelled] do
    {:noreply, socket |> leave_room() |> push_event("room_over", %{id: id, title: room.title})}
  end

  def handle_info(_message, socket), do: {:noreply, socket}

  defp unread(socket, count),
    do: socket |> assign(:unread, count) |> push_event("unread", %{count: count})

  defp toast(%{actor: nil} = notification), do: Map.delete(toast_about(notification), :who)
  defp toast(notification), do: toast_about(notification)

  defp toast_about(notification) do
    profile = notification.actor && notification.actor.profile

    %{
      who: profile && profile.display_name,
      face: profile && profile.avatar_url,
      text: NotificationText.message(notification),
      icon: NotificationText.icon(notification),
      href: NotificationText.path(notification)
    }
  end

  # ── Render ────────────────────────────────────────────────────────────

  defp install_steps do
    [
      "Press the Share button of your browser.",
      "Choose \"Add to Home Screen\", then \"Add\".",
      "Open Khenes from there and press \"Remind me\" or \"Turn on\" again."
    ]
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div id="dock-controls" class="dock" phx-hook="Dock" phx-update="ignore" data-unread={@unread}>
      <section data-dock="air" class="dock-air" aria-label="You are live" hidden>
        <div class="mx-auto max-w-5xl h-full px-4 sm:px-6 flex items-center gap-3 text-sm">
          <span class="size-2.5 rounded-full bg-current shrink-0"></span>
          <.link navigate={~p"/gatherings/new"} class="flex-1 min-w-0 flex items-center gap-4">
            <strong class="truncate" data-dock="air-title"></strong>
            <span data-dock="air-time" class="tabular-nums"></span>
            <span data-dock="air-count" class="hidden sm:inline whitespace-nowrap"></span>
          </.link>
          <.mute_button id="dock-mute" class="btn btn-sm" />
          <.link navigate={~p"/gatherings/new"} class="btn btn-sm whitespace-nowrap">Studio</.link>
        </div>
      </section>

      <section data-dock="player" class="dock-player" aria-label="Now playing" hidden>
        <span class="dock-progress only-post md:hidden"></span>
        <div class="mx-auto max-w-5xl h-full px-4 sm:px-6 flex items-center gap-3 sm:gap-4">
          <.play_button title="what is in the player" size={:sm} />

          <.link
            navigate="#"
            data-dock="link"
            class="flex items-center gap-3 min-w-0 flex-1 md:flex-none md:w-60 group"
          >
            <span class="avatar relative size-10 rounded-full overflow-hidden bg-sunken shrink-0 hidden sm:block">
              <span
                data-dock="initial"
                class="avatar-initial size-full flex items-center justify-center font-serif text-ink-2"
              ></span>
              <img data-dock="art" alt="" class="absolute inset-0 size-full object-cover" hidden />
            </span>
            <span class="min-w-0">
              <span
                data-dock="title"
                class="block truncate text-sm font-semibold group-hover:text-red"
              ></span>
              <span data-dock="by" class="meta block truncate"></span>
            </span>
          </.link>

          <div class="only-post hidden md:flex flex-1 min-w-0 items-center gap-2">
            <button
              type="button"
              data-skip="-15"
              class="btn btn-quiet btn-sm px-2! tabular-nums"
              aria-label="Back 15 seconds"
            >
              -15
            </button>
            <span data-time class="meta tabular-nums w-11 text-right">0:00</span>
            <.progress_line />
            <span data-left class="meta tabular-nums w-12"></span>
            <button
              type="button"
              data-skip="15"
              class="btn btn-quiet btn-sm px-2! tabular-nums"
              aria-label="Forward 15 seconds"
            >
              +15
            </button>
            <button
              type="button"
              data-rate
              class="btn btn-quiet btn-sm px-2! w-14 tabular-nums"
              aria-label="Speed"
            >
              1×
            </button>
          </div>
          <div class="only-room hidden md:flex flex-1 items-center gap-4">
            <span class="live">Live</span>
          </div>

          <button type="button" data-dock="behind" data-catch-up class="btn btn-sm" hidden>
            Back to live
          </button>
          <button
            type="button"
            data-dock="next"
            class="btn btn-quiet btn-icon"
            aria-label="Next recording"
            hidden
          >
            <.icon name="hero-forward-solid" class="size-4.5" />
          </button>
          <button
            type="button"
            data-dock="close"
            class="btn btn-quiet btn-icon -mr-2"
            title="Stop and close"
            aria-label="Stop and close the player"
          >
            <.icon name="hero-x-mark" class="size-5" />
          </button>
        </div>
      </section>
    </div>

    <div id="toasts" class="toasts" role="status" aria-live="polite" phx-update="ignore"></div>

    <.dialog id="install-ios" title="Put Khenes on your Home Screen">
      <p class="text-ink-2 leading-relaxed">
        On an iPhone or iPad this is what lets Khenes tell you when someone goes live, also while it
        is closed.
      </p>
      <ol class="mt-4 rows">
        <li :for={{step, n} <- Enum.with_index(install_steps(), 1)} class="row">
          <span class="size-7 shrink-0 rounded-full bg-sunken flex items-center justify-center text-sm font-semibold">
            {n}
          </span>
          <span>{step}</span>
        </li>
      </ol>
    </.dialog>

    <.dialog id="no-push" title="This browser can't remind you">
      <p class="text-ink-2 leading-relaxed">
        <span class="push-denied">
          Notifications from Khenes are blocked here. Allow them in the browser's settings for this
          site and press the button again.
        </span>
        <span class="push-unsupported">
          It has no way to reach you once Khenes is closed.
        </span>
        Putting it in your calendar works everywhere.
      </p>
      <div class="mt-6 flex flex-wrap justify-end gap-2">
        <.link :if={!@user_id} navigate={~p"/users/register"} class="btn" data-dialog-close>
          Create an account
        </.link>
        <a id="no-push-calendar" data-calendar href="#" class="btn btn-primary" download>
          <.icon name="hero-calendar" /> Add to calendar
        </a>
      </div>
    </.dialog>
    """
  end
end
