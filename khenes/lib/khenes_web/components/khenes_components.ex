defmodule KhenesWeb.KhenesComponents do
  @moduledoc """
  What every page is made of: headings, empty states, people, dialogs, menus,
  and how times and numbers are written. Posts, players and live rooms have
  modules of their own next to this one; the CSS classes used here are in
  `assets/css/app.css`.
  """
  use Phoenix.Component

  use Phoenix.VerifiedRoutes,
    endpoint: KhenesWeb.Endpoint,
    router: KhenesWeb.Router,
    statics: KhenesWeb.static_paths()

  import KhenesWeb.CoreComponents, only: [icon: 1]

  @doc "The heading block at the top of a page, with optional actions on the right."
  attr :title, :string, required: true
  attr :subtitle, :string, default: nil
  slot :actions

  def page_header(assigns) do
    ~H"""
    <div class="flex flex-wrap items-end justify-between gap-4 pb-6">
      <div class="min-w-0">
        <h1 class="title">{@title}</h1>
        <p :if={@subtitle} class="mt-2 text-ink-2">{@subtitle}</p>
      </div>
      <div :if={@actions != []} class="flex flex-wrap gap-2">{render_slot(@actions)}</div>
    </div>
    """
  end

  @doc "What a list shows when it has nothing in it."
  attr :title, :string, required: true
  slot :inner_block
  slot :actions

  def empty_state(assigns) do
    ~H"""
    <div class="empty border-t border-rule">
      <h2 class="heading">{@title}</h2>
      <p :if={@inner_block != []}>{render_slot(@inner_block)}</p>
      <div :if={@actions != []} class="mt-5 flex flex-wrap gap-2">{render_slot(@actions)}</div>
    </div>
    """
  end

  attr :count, :integer, required: true
  attr :label, :string, required: true
  attr :navigate, :any, default: nil

  def stat(assigns) do
    ~H"""
    <.link :if={@navigate} navigate={@navigate} class="block py-3 group">
      <span data-count class="block font-serif text-2xl leading-none group-hover:text-red">
        {@count}
      </span>
      <span class="meta">{@label}</span>
    </.link>
    <div :if={!@navigate} class="py-3">
      <span data-count class="block font-serif text-2xl leading-none">{@count}</span>
      <span class="meta">{@label}</span>
    </div>
    """
  end

  @doc """
  Someone's picture over the first letter of their name, which is what shows
  while there is no picture, or when its file is missing.
  """
  attr :avatar_url, :string, default: nil
  attr :display_name, :string, required: true
  attr :size, :string, default: "size-16"

  def avatar(assigns) do
    ~H"""
    <div
      role="img"
      aria-label={@display_name}
      class={["avatar relative rounded-full overflow-hidden shrink-0 bg-sunken", @size]}
    >
      <div class="avatar-initial size-full flex items-center justify-center font-serif text-ink-2">
        {initial(@display_name)}
      </div>
      <div
        :if={@avatar_url}
        class="absolute inset-0 bg-cover bg-center"
        style={picture_style(@avatar_url)}
      >
      </div>
    </div>
    """
  end

  @doc """
  The style that fills an element with the picture at `url`. As a background, a
  picture whose file is missing leaves what is under it to be seen, where an
  `<img>` would draw the browser's broken-image mark.
  """
  def picture_style(url) do
    # What would end the quotes it is put in.
    safe = Regex.replace(~r/["\\\s]/, url, &URI.encode(&1, fn _ -> false end))
    ~s|background-image: url("#{safe}")|
  end

  defp initial(name) when is_binary(name) do
    name |> String.trim() |> String.first() |> Kernel.||("?") |> String.upcase()
  end

  defp initial(_), do: "?"

  @doc """
  A dialog. A button with `data-dialog-open={id}` opens it, so does
  `push_event(socket, "dialog", %{id: id, open: true})`; anything inside it with
  `data-dialog-close` closes it. See `assets/js/ui/dialog.js`.
  """
  attr :id, :string, required: true
  attr :title, :string, required: true
  attr :on_close, :any, default: nil, doc: "LiveView JS to run once it is closed"
  attr :rest, :global
  slot :inner_block, required: true

  def dialog(assigns) do
    ~H"""
    <dialog
      id={@id}
      class="dialog"
      aria-labelledby={"#{@id}-title"}
      data-on-close={@on_close}
      {@rest}
    >
      <div class="flex items-start justify-between gap-4 pb-3">
        <h2 id={"#{@id}-title"} class="heading">{@title}</h2>
        <button
          type="button"
          data-dialog-close
          class="btn btn-quiet btn-icon -mt-1 -mr-1"
          aria-label="Close"
        >
          <.icon name="hero-x-mark" class="size-5" />
        </button>
      </div>
      {render_slot(@inner_block)}
    </dialog>
    """
  end

  @doc """
  Asks before something that cannot be taken back. `event` goes to the page once
  they agree.
  """
  attr :id, :string, required: true
  attr :title, :string, required: true
  attr :event, :any, required: true, doc: "an event name or LiveView JS"
  attr :yes, :string, required: true
  attr :no, :string, default: "Cancel"
  slot :inner_block, required: true

  def confirm(assigns) do
    ~H"""
    <.dialog id={@id} title={@title}>
      <div class="text-ink-2 leading-relaxed">{render_slot(@inner_block)}</div>
      <div class="flex flex-wrap justify-end gap-2 pt-6">
        <button type="button" data-dialog-close class="btn">{@no}</button>
        <button type="button" data-dialog-close phx-click={@event} class="btn btn-primary">
          {@yes}
        </button>
      </div>
    </.dialog>
    """
  end

  @doc "A button that hands a link to the phone's share sheet, or copies it."
  attr :path, :string, required: true
  attr :title, :string, required: true
  attr :class, :any, default: "btn btn-sm"
  attr :label, :string, default: "Share"
  attr :rest, :global

  def share_button(assigns) do
    ~H"""
    <button type="button" data-share={@path} data-share-title={@title} class={@class} {@rest}>
      <.icon name="hero-arrow-up-on-square" /> {@label}
    </button>
    """
  end

  @doc """
  Cling to someone, or let go. It answers the press at once (`ui/press.js`); the
  page handles the `cling` event with their `id`.
  """
  attr :id, :string, required: true
  attr :user_id, :string, required: true
  attr :clinging?, :boolean, required: true
  attr :size, :string, default: "btn-sm"

  def cling_button(assigns) do
    ~H"""
    <button
      type="button"
      id={@id}
      data-flip
      phx-click="cling"
      phx-value-id={@user_id}
      class={["btn btn-cling", @size]}
      aria-pressed={to_string(@clinging?)}
    >
      <span class="when-off">Cling</span>
      <span class="when-on">Clinging</span>
    </button>
    """
  end

  @doc "Someone on one line, with a way to cling to them unless it is you."
  attr :id, :string, required: true
  attr :user, :map, required: true
  attr :note, :any, default: nil, doc: "said under their name instead of their tagline"
  attr :clinging?, :boolean, required: true
  attr :you?, :boolean, default: false

  def person_row(assigns) do
    assigns = assign(assigns, :line, assigns.note || assigns.user.profile.tagline)

    ~H"""
    <div id={@id} class="row">
      <.link navigate={~p"/profile/#{@user.id}"} class="flex items-center gap-3 flex-1 min-w-0 group">
        <.avatar
          avatar_url={@user.profile.avatar_url}
          display_name={@user.profile.display_name}
          size="size-10"
        />
        <span class="min-w-0">
          <span class="row-title block truncate group-hover:text-red">
            {@user.profile.display_name}
          </span>
          <span :if={@line not in [nil, ""]} class="meta block truncate">{@line}</span>
        </span>
      </.link>
      <span :if={@you?} class="meta">You</span>
      <.cling_button :if={!@you?} id={"#{@id}-cling"} user_id={@user.id} clinging?={@clinging?} />
    </div>
    """
  end

  @doc """
  People someone might want to cling to: `people` as `Khenes.Social.suggest_for/2`
  gives them, `clung` the ids they have clung to since.
  """
  attr :id, :string, required: true
  attr :people, :list, required: true
  attr :clung, :any, required: true, doc: "a MapSet of ids"

  def suggestions(assigns) do
    ~H"""
    <section :if={@people != []} id={@id} aria-labelledby={"#{@id}-title"}>
      <h2 id={"#{@id}-title"} class="heading pb-3">People to cling to</h2>
      <div class="rows">
        <.person_row
          :for={%{user: user, mutuals: mutuals} <- @people}
          id={"#{@id}-#{user.id}"}
          user={user}
          note={mutuals > 0 && "#{mutuals} of your people #{plural(mutuals, "clings", "cling")} here"}
          clinging?={user.id in @clung}
        />
      </div>
    </section>
    """
  end

  # ── Times and numbers ─────────────────────────────────────────────────

  @doc ~S|The word for `n` of something: `plural(2, "listener")` is "listeners".|
  def plural(n, one, many \\ nil)
  def plural(1, one, _many), do: one
  def plural(_n, one, many), do: many || one <> "s"

  @doc "Milliseconds as 4:05, or 1:02:05 from an hour up."
  def format_duration(ms) when is_integer(ms) do
    seconds = div(ms, 1000)
    {hours, rest} = {div(seconds, 3600), rem(seconds, 3600)}
    tail = "#{two(rem(rest, 60))}"

    if hours > 0,
      do: "#{hours}:#{two(div(rest, 60))}:#{tail}",
      else: "#{div(rest, 60)}:#{tail}"
  end

  def format_duration(_), do: "0:00"

  defp two(n), do: n |> Integer.to_string() |> String.pad_leading(2, "0")

  @doc "How long ago something happened. Hold the pointer over it for the date."
  attr :at, :any, required: true

  def time(assigns) do
    ~H"""
    <time datetime={DateTime.to_iso8601(@at)} title={Calendar.strftime(@at, "%-d %B %Y, %H:%M UTC")}>{time_ago(
      @at
    )}</time>
    """
  end

  @doc "How long ago something happened, as short as it can be said."
  def time_ago(datetime) do
    diff = DateTime.diff(DateTime.utc_now(), datetime, :second)

    cond do
      diff < 60 -> "now"
      diff < 3600 -> "#{div(diff, 60)}m"
      diff < 86_400 -> "#{div(diff, 3600)}h"
      diff < 604_800 -> "#{div(diff, 86_400)}d"
      diff < 2_419_200 -> "#{div(diff, 604_800)}w"
      true -> Calendar.strftime(datetime, "%b %-d")
    end
  end
end
