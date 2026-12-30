defmodule KhenesWeb.PlanComponents do
  @moduledoc """
  Gatherings that are still to come: a line in a list, the announcement in the
  feed, and the buttons to be reminded.

  The server does not know what time it is where someone lives, so it writes UTC
  and `assets/js/ui/moment.mjs` puts it on their own clock before they see it.
  """
  use Phoenix.Component

  use Phoenix.VerifiedRoutes,
    endpoint: KhenesWeb.Endpoint,
    router: KhenesWeb.Router,
    statics: KhenesWeb.static_paths()

  import KhenesWeb.CoreComponents, only: [icon: 1]
  import KhenesWeb.KhenesComponents, only: [avatar: 1]

  alias Khenes.Gatherings.Gathering

  @doc """
  A moment on the reader's own clock:

    * `:full`: "Sunday, 9:00 AM", with the date when it is further away
    * `:until`: "in 3 days", and in the last hour a countdown
    * `:day` and `:month`: for a calendar leaf
  """
  attr :at, :any, required: true
  attr :as, :atom, default: :full, values: [:full, :until, :day, :month]
  attr :class, :any, default: nil

  def moment(assigns) do
    ~H"""
    <time datetime={DateTime.to_iso8601(@at)} data-moment={@as} class={@class}>{in_utc(@as, @at)}</time>
    """
  end

  @doc "The same for where no script runs, such as the preview of a shared link."
  def in_utc(:full, at), do: Calendar.strftime(at, "%a %-d %b, %H:%M UTC")
  def in_utc(:until, _at), do: ""
  def in_utc(:day, at), do: Calendar.strftime(at, "%-d")
  def in_utc(:month, at), do: Calendar.strftime(at, "%b")

  @doc "A leaf from a calendar."
  attr :at, :any, required: true

  def leaf(assigns) do
    ~H"""
    <span class="leaf" aria-hidden="true">
      <.moment at={@at} as={:month} class="leaf-month" />
      <.moment at={@at} as={:day} class="leaf-day" />
    </span>
    """
  end

  @doc """
  Asks to be reminded, or takes it back. For a member the page handles `remind`
  with the `id` (`KhenesWeb.ComingUp`); for a visitor `assets/js/push/index.js`
  asks their browser and tells the dock.
  """
  attr :gathering, :any, required: true
  attr :reminded?, :boolean, default: false
  attr :member?, :boolean, required: true
  attr :id, :string, required: true
  attr :size, :string, default: "btn-sm"

  def remind_button(assigns) do
    ~H"""
    <button
      type="button"
      id={@id}
      data-flip={@member?}
      data-remind={@gathering.id}
      phx-click={@member? && "remind"}
      phx-value-id={@gathering.id}
      class={["btn btn-cling shrink-0", @size]}
      aria-pressed={to_string(@reminded?)}
    >
      <.icon name="hero-bell" class="when-off size-4" />
      <.icon name="hero-check" class="when-on size-4" />
      <span class="when-off">Remind me</span>
      <span class="when-on">Reminder set</span>
    </button>
    """
  end

  @doc "A planned Gathering in a list, as `KhenesWeb.ComingUp` keeps them."
  attr :plan, :map,
    required: true,
    doc: "%{gathering: gathering, going: %{count: n, mine?: bool}}"

  attr :viewer, :any, default: nil
  attr :by?, :boolean, default: true, doc: "say who hosts it"

  def plan_row(assigns) do
    assigns =
      assign(assigns,
        gathering: assigns.plan.gathering,
        going: assigns.plan.going,
        mine?: assigns.viewer != nil and assigns.viewer.id == assigns.plan.gathering.user_id
      )

    ~H"""
    <div id={"plan-#{@gathering.id}"} class="row">
      <.link
        navigate={~p"/gatherings/#{@gathering.id}"}
        class="flex items-center gap-4 flex-1 min-w-0 group"
      >
        <.leaf at={@gathering.scheduled_for} />
        <span class="flex-1 min-w-0">
          <span class="row-title block line-clamp-2 break-words leading-snug group-hover:text-red">{@gathering.title}</span>
          <span class="meta block">
            <.moment at={@gathering.scheduled_for} />
          </span>
          <span class="meta block truncate">
            <span :if={@by?}>{@gathering.user.profile.display_name}</span><span :if={
              @by? and @going.count > 0
            }>, </span><span :if={@going.count > 0} class="tabular-nums">{@going.count} going</span>
          </span>
        </span>
      </.link>
      <.link
        :if={@mine?}
        navigate={~p"/gatherings/new?#{[plan: @gathering.id]}"}
        class="btn btn-sm shrink-0"
      >
        Studio
      </.link>
      <.remind_button
        :if={!@mine?}
        id={"remind-#{@gathering.id}"}
        gathering={@gathering}
        reminded?={@going.mine?}
        member?={@viewer != nil}
      />
    </div>
    """
  end

  @doc """
  A planned Gathering as a post in the feed. The same post tells what became of
  it: it is on now, it is over, it was called off.
  """
  attr :id, :string, required: true
  attr :gathering, :any, required: true
  attr :host, :any, required: true
  attr :going, :map, required: true
  attr :viewer, :any, default: nil

  def announcement(assigns) do
    assigns =
      assign(assigns,
        planned?: Gathering.planned?(assigns.gathering),
        mine?: assigns.viewer != nil and assigns.viewer.id == assigns.gathering.user_id
      )

    ~H"""
    <div id={@id} class="panel">
      <div class="flex items-start gap-4">
        <.leaf at={@gathering.scheduled_for || @gathering.inserted_at} />
        <div class="flex-1 min-w-0">
          <p class="text-sm">
            <%= case @gathering.status do %>
              <% :live -> %>
                <span class="live">Live now</span>
              <% :scheduled -> %>
                <.moment at={@gathering.scheduled_for} class="font-semibold text-red" />
                <.moment at={@gathering.scheduled_for} as={:until} class="meta ml-2" />
              <% :ended -> %>
                <span class="meta">It was live</span>
              <% :cancelled -> %>
                <span class="font-semibold text-ink-2">Called off</span>
              <% :missed -> %>
                <span class="font-semibold text-ink-2">It didn't happen</span>
            <% end %>
          </p>
          <.link
            navigate={~p"/gatherings/#{@gathering.id}"}
            class="heading mt-1 block break-words hover:text-red"
          >
            {@gathering.title}
          </.link>
          <p
            :if={@gathering.note not in [nil, ""]}
            class="mt-2 text-ink-2 leading-relaxed line-clamp-4 whitespace-pre-line break-words"
            phx-no-format
          >{@gathering.note}</p>
        </div>
      </div>

      <div
        :if={@gathering.status != :cancelled}
        class="mt-4 flex flex-wrap items-center gap-x-4 gap-y-2"
      >
        <.remind_button
          :if={@planned? and !@mine?}
          id={"#{@id}-remind"}
          gathering={@gathering}
          reminded?={@going.mine?}
          member?={@viewer != nil}
        />
        <.link
          :if={@planned? and @mine?}
          navigate={~p"/gatherings/new?#{[plan: @gathering.id]}"}
          class="btn btn-sm"
        >
          Open the studio
        </.link>
        <.link
          :if={@gathering.status == :live}
          navigate={~p"/gatherings/#{@gathering.id}"}
          class="btn btn-primary btn-sm"
        >
          Join
        </.link>
        <.link
          :if={@gathering.status == :ended}
          navigate={~p"/gatherings/#{@gathering.id}"}
          class="btn btn-sm"
        >
          Hear it
        </.link>
        <span :if={@planned? and @going.count > 0} class="meta tabular-nums">
          {@going.count} going
        </span>
      </div>
    </div>
    """
  end

  @doc "Puts it in the calendar people already look at."
  attr :gathering, :any, required: true
  attr :id, :string, default: "calendar-menu"

  def calendar_menu(assigns) do
    ~H"""
    <details id={@id} data-menu>
      <summary class="btn"><.icon name="hero-calendar" /> Add to calendar</summary>
      <div class="menu left-0 right-auto!">
        <a
          href={KhenesWeb.CalendarController.google_url(@gathering)}
          target="_blank"
          rel="noopener"
          class="menu-item"
          data-menu-close
        >
          Google Calendar
        </a>
        <a
          href={~p"/gatherings/#{@gathering.id}/calendar.ics"}
          class="menu-item"
          data-menu-close
          download
        >
          Apple, Outlook and others
        </a>
      </div>
    </details>
    """
  end

  @doc "How often it comes back, in words."
  def repeats(:daily), do: "Every day"
  def repeats(:weekdays), do: "Monday to Friday"
  def repeats(:weekly), do: "Every week"
  def repeats(:fortnightly), do: "Every two weeks"
  def repeats(nil), do: nil

  @doc "Someone who is going, or several, as faces and a number."
  attr :people, :list, required: true
  attr :count, :integer, required: true

  def going(assigns) do
    ~H"""
    <div :if={@count > 0} id="going" class="flex items-center gap-3 text-sm text-ink-2">
      <span :if={@people != []} class="faces">
        <.avatar
          :for={person <- @people}
          avatar_url={person.avatar_url}
          display_name={person.name}
          size="size-8"
        />
      </span>
      <span class="tabular-nums"><span data-count>{@count}</span> going</span>
    </div>
    """
  end
end
