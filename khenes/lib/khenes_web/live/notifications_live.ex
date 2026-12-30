defmodule KhenesWeb.NotificationsLive do
  @moduledoc """
  What other people did: clings, comments, hearts, torches and live rooms. The
  same thing done by several people in a day is one line with their faces.

  Opening the page reads everything. What was new stays marked for as long as
  the page is open.

  It is also where someone decides what may reach their phone. Whether this
  browser can be reached at all is known by the browser, which shows the right
  part of the panel (`assets/js/push/index.js`).
  """

  use KhenesWeb, :live_view

  on_mount {KhenesWeb.UserAuth, :require_authenticated}

  alias Khenes.{Notifications, Push, Social}
  alias KhenesWeb.NotificationText

  @impl true
  def mount(_params, _session, socket) do
    user = socket.assigns.current_scope.user

    if connected?(socket),
      do: Phoenix.PubSub.subscribe(Khenes.PubSub, "user:#{user.id}:notifications")

    {:ok, socket |> assign(page_title: "Notifications", user: user, new: MapSet.new()) |> load()}
  end

  # The page is drawn once before it is connected. Reading them then would lose
  # what was new by the time anyone sees it.
  defp load(%{assigns: %{user: user, new: new}} = socket) do
    all = Notifications.list_for_user(user.id)
    new = for n <- all, n.read_at == nil, into: new, do: n.id
    if connected?(socket), do: Notifications.mark_all_read(user.id)

    entries =
      all
      |> Enum.map(&if(&1.id in new, do: %{&1 | read_at: nil}, else: &1))
      |> Notifications.group()

    clingers = for %{type: :cling, actors: [actor]} <- entries, do: actor.id

    assign(socket,
      new: new,
      days: by_day(entries),
      clung: Social.clinging_set(user.id, clingers)
    )
  end

  defp by_day(entries) do
    today = Date.utc_today()

    entries
    |> Enum.chunk_by(&day(DateTime.to_date(&1.inserted_at), today))
    |> Enum.map(fn [first | _] = same ->
      {day(DateTime.to_date(first.inserted_at), today), same}
    end)
  end

  defp day(date, today) do
    case Date.diff(today, date) do
      n when n <= 0 -> "Today"
      1 -> "Yesterday"
      n when n < 7 -> "This week"
      _ -> "Earlier"
    end
  end

  @impl true
  def handle_event("cling", %{"id" => id}, %{assigns: %{user: user}} = socket) do
    change =
      if Social.toggle_cling(user.id, id), do: &MapSet.put(&1, id), else: &MapSet.delete(&1, id)

    {:noreply, update(socket, :clung, change)}
  end

  def handle_event("allow", %{"kind" => kind}, %{assigns: %{user: user}} = socket) do
    if kind in Push.kinds() do
      {:ok, user} = Push.allow(user, kind, kind not in user.push_kinds)
      {:noreply, assign(socket, :user, user)}
    else
      {:noreply, socket}
    end
  end

  @impl true
  def handle_info({:notification_created, _notification}, socket), do: {:noreply, load(socket)}
  def handle_info(_message, socket), do: {:noreply, socket}

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} active={:alerts}>
      <div class="mx-auto max-w-2xl">
        <h1 class="title pb-2">Notifications</h1>
        {on_your_phone(assigns)}

        <section :for={{day, entries} <- @days} class="pt-6">
          <h2 class="label">{day}</h2>
          <div class="rows">
            <div
              :for={entry <- entries}
              id={"n-#{entry.id}"}
              data-new={entry.unread?}
              class="row"
            >
              <.link
                navigate={NotificationText.path(entry)}
                class="flex items-center gap-3.5 flex-1 min-w-0 group"
              >
                <span class="w-14 shrink-0 flex">{faces_or_icon(assigns, entry)}</span>
                <span class="flex-1 min-w-0">
                  <span class="block text-sm leading-snug">
                    <span :if={entry.actors != []} class="font-semibold group-hover:text-red">
                      {names(entry.actors)}
                    </span>
                    {NotificationText.message(entry)}
                  </span>
                  <span class="meta flex gap-2 mt-0.5">
                    <.time at={entry.inserted_at} />
                    <span :if={about(entry)} class="truncate">{about(entry)}</span>
                    <.moment :if={due(entry)} at={due(entry)} class="shrink-0 font-semibold" />
                  </span>
                </span>
              </.link>
              <.cling_button
                :for={actor <- entry.actors}
                :if={entry.type == :cling}
                id={"cling-#{actor.id}"}
                user_id={actor.id}
                clinging?={actor.id in @clung}
              />
              <span :if={entry.unread?} class="size-2 rounded-full bg-red shrink-0">
                <span class="sr-only">New</span>
              </span>
            </div>
          </div>
        </section>

        <.empty_state :if={@days == []} title="Nothing yet.">
          When someone clings to you, answers you, hearts a post or goes live, you'll read it here.
        </.empty_state>
      </div>
    </Layouts.app>
    """
  end

  @kinds [
    {"live", "Someone you cling to goes live"},
    {"planned", "They plan a Gathering"},
    {"replies", "Comments, and people who cling to you"},
    {"reactions", "Hearts and torches"}
  ]

  defp on_your_phone(assigns) do
    assigns = assign(assigns, :kinds, @kinds)

    ~H"""
    <section id="push" class="panel mt-4" aria-labelledby="push-title">
      <div class="flex items-center justify-between gap-4">
        <div class="min-w-0">
          <h2 id="push-title" class="heading">
            <span class="push-on">This device tells you</span>
            <span class="unless-push-on">Know it when Khenes is closed</span>
          </h2>
          <p class="mt-1 text-sm text-ink-2 leading-relaxed">
            <span class="push-on">Also with the screen locked. What you asked to be reminded of always comes through.</span>
            <span class="push-off">Hear about it on this device the moment someone goes live.</span>
            <span class="push-install">Put Khenes on your Home Screen first, then it can tell you.</span>
            <span class="push-denied">You blocked notifications here. Allow them in the browser's settings for this site.</span>
            <span class="push-unsupported">This browser can't do that. Another one on this device might.</span>
          </p>
        </div>
        <button type="button" data-push-on class="push-off btn btn-primary btn-sm shrink-0">
          Turn on
        </button>
        <button
          type="button"
          data-dialog-open="install-ios"
          class="push-install btn btn-primary btn-sm shrink-0"
        >
          Show me how
        </button>
        <button type="button" data-push-off class="push-on btn btn-sm shrink-0">Turn off</button>
      </div>
      <ul class="push-on mt-4 rows">
        <li :for={{kind, what} <- @kinds}>
          <label class="flex items-center justify-between gap-4 py-3 text-sm cursor-pointer">
            {what}
            <input
              type="checkbox"
              id={"allow-#{kind}"}
              class="switch"
              checked={kind in @user.push_kinds}
              phx-click="allow"
              phx-value-kind={kind}
            />
          </label>
        </li>
      </ul>
    </section>
    """
  end

  defp faces_or_icon(assigns, %{actors: []} = entry) do
    assigns = assign(assigns, :entry, entry)

    ~H"""
    <span class="flex items-center justify-center size-10 rounded-full bg-sunken">
      <.icon name={NotificationText.icon(@entry)} class="size-5" />
    </span>
    """
  end

  defp faces_or_icon(assigns, entry) do
    assigns = assign(assigns, entry: entry, faces: Enum.take(entry.actors, 2))

    ~H"""
    <span class="relative">
      <span class="faces">
        <.avatar
          :for={actor <- @faces}
          avatar_url={actor.profile.avatar_url}
          display_name={actor.profile.display_name}
          size={if match?([_], @faces), do: "size-10", else: "size-8"}
        />
      </span>
      <span class="absolute -right-1.5 -bottom-1 flex items-center justify-center size-5 rounded-full bg-paper">
        <.icon name={NotificationText.icon(@entry)} class="size-3.5 text-red" />
      </span>
    </span>
    """
  end

  defp names([one]), do: one.profile.display_name
  defp names([one, two]), do: "#{one.profile.display_name} and #{two.profile.display_name}"

  defp names([one, two | more]) do
    n = length(more)
    "#{one.profile.display_name}, #{two.profile.display_name} and #{n} #{plural(n, "other")}"
  end

  # When it is, for news about one that is still to come.
  defp due(%{gathering: %{status: :scheduled, scheduled_for: at}}), do: at
  defp due(_entry), do: nil

  defp about(%{type: :cling}), do: nil
  defp about(%{gathering: %{title: title}}), do: title

  defp about(%{post: %{kind: :image_set, title: title}}) when title in [nil, ""],
    do: "Your photos"

  defp about(%{post: %{} = post}), do: headline(post)
  defp about(_entry), do: nil
end
