defmodule KhenesWeb.Layouts do
  @moduledoc """
  The one app shell: a masthead on wide screens, a masthead plus a tab bar on
  phones. Every page renders inside `app/1`.

  What stays while pages change (the player, the "on air" strip, messages) is
  not here but in `KhenesWeb.DockLive`, which `root.html.heex` puts after the
  page. The unread count is kept there too: badges here are empty and filled in
  by CSS, so a page never has to ask for the number.
  """
  use KhenesWeb, :html

  embed_templates "layouts/*"

  attr :flash, :map, required: true, doc: "the map of flash messages"

  attr :current_scope, :map,
    default: nil,
    doc: "the current [scope](https://phoenix.hexdocs.pm/scopes.html)"

  attr :active, :atom,
    default: nil,
    values: [nil, :feed, :live, :studio, :alerts, :profile, :settings],
    doc: "which navigation entry is the current page"

  slot :bar, doc: "a full-width strip under the masthead"
  slot :aside, doc: "a second column, on wide screens only"
  slot :inner_block, required: true

  def app(assigns) do
    ~H"""
    <div class="min-h-[calc(100dvh-var(--floor))] flex flex-col">
      <header class="sticky top-0 z-30 h-(--masthead) bg-paper border-b border-rule">
        <div class="mx-auto max-w-5xl h-full px-4 sm:px-6 flex items-center justify-between gap-4">
          <div class="flex items-center gap-8 h-full">
            <.link navigate={if @current_scope, do: ~p"/feed", else: ~p"/"} aria-label="Khenes home">
              <.logo class="h-9" />
            </.link>

            <nav class="hidden md:flex items-stretch gap-6 h-full" aria-label="Main">
              <.link
                navigate={~p"/feed"}
                class="nav-link"
                data-go="feed"
                aria-current={current(@active, :feed)}
              >
                Feed
              </.link>
              <.link
                navigate={~p"/gatherings"}
                class="nav-link"
                data-go="live"
                aria-current={current(@active, :live)}
              >
                Live now
              </.link>
              <%= if @current_scope do %>
                <.link
                  navigate={~p"/notifications"}
                  class="nav-link"
                  data-go="alerts"
                  aria-current={current(@active, :alerts)}
                >
                  Notifications <span class="unread"></span>
                </.link>
                <.link
                  navigate={~p"/profile/#{@current_scope.user.id}"}
                  class="nav-link"
                  data-go="profile"
                  aria-current={current(@active, :profile)}
                >
                  Profile
                </.link>
              <% end %>
            </nav>
          </div>

          <div class="flex items-center gap-2">
            <%= if @current_scope do %>
              <.link
                navigate={~p"/gatherings/new"}
                class={["btn btn-primary btn-sm hidden", @active != :studio && "md:inline-flex"]}
                data-go="studio"
              >
                <.icon name="hero-microphone" /> Go live
              </.link>
              <.account_menu user={@current_scope.user} />
            <% else %>
              <.theme_button />
              <.link navigate={~p"/users/log-in"} class="btn btn-quiet btn-sm">Log in</.link>
              <.link navigate={~p"/users/register"} class="btn btn-primary btn-sm">Sign up</.link>
            <% end %>
          </div>
        </div>
      </header>

      {render_slot(@bar)}

      <main class="flex-1 w-full mx-auto max-w-5xl px-4 sm:px-6 py-8 sm:py-10">
        <%= if @aside == [] do %>
          {render_slot(@inner_block)}
        <% else %>
          <div class="lg:grid lg:grid-cols-[minmax(0,1fr)_19rem] lg:gap-14">
            <div class="min-w-0 mx-auto w-full max-w-2xl">{render_slot(@inner_block)}</div>
            <aside class="hidden lg:block">
              <div class="sticky top-[calc(var(--masthead)+2.5rem)] space-y-10">
                {render_slot(@aside)}
              </div>
            </aside>
          </div>
        <% end %>
      </main>

      <footer class="border-t border-rule">
        <div class="mx-auto max-w-5xl px-4 sm:px-6 py-6 flex flex-wrap items-center justify-between gap-3 meta">
          <span>&copy; {Date.utc_today().year} Khenes, the gathering place</span>
          <span class="flex gap-5">
            <.link navigate={~p"/gatherings"} class="hover:text-ink">Live now</.link>
            <.link navigate={~p"/feed"} class="hover:text-ink">Feed</.link>
            <button
              type="button"
              data-install
              class="if-installable cursor-pointer hover:text-ink"
            >
              Install the app
            </button>
            <button
              type="button"
              data-dialog-open="shortcuts"
              class="hidden md:inline cursor-pointer hover:text-ink"
            >
              Keyboard shortcuts
            </button>
          </span>
        </div>
      </footer>

      <nav
        class="md:hidden fixed inset-x-0 bottom-0 z-40 h-(--tabbar) flex items-start bg-paper border-t border-rule"
        aria-label="Main"
      >
        <.link navigate={~p"/feed"} class="tabbar-link" aria-current={current(@active, :feed)}>
          <.icon name="hero-newspaper" class="size-5" /> Feed
        </.link>
        <.link navigate={~p"/gatherings"} class="tabbar-link" aria-current={current(@active, :live)}>
          <.icon name="hero-signal" class="size-5" /> Live
        </.link>
        <.link
          navigate={if @current_scope, do: ~p"/gatherings/new", else: ~p"/users/log-in"}
          class="flex-1 flex justify-center py-1.5"
          aria-current={current(@active, :studio)}
          aria-label="Go live"
        >
          <span class="tabbar-go"><.icon name="hero-microphone" class="size-5" /></span>
        </.link>
        <%= if @current_scope do %>
          <.link
            navigate={~p"/notifications"}
            class="tabbar-link"
            aria-current={current(@active, :alerts)}
          >
            <.icon name="hero-bell" class="size-5" /> Alerts
            <span class="unread absolute top-1 left-1/2 ml-1"></span>
          </.link>
          <.link
            navigate={~p"/profile/#{@current_scope.user.id}"}
            class="tabbar-link"
            aria-current={current(@active, :profile)}
          >
            <.icon name="hero-user" class="size-5" /> You
          </.link>
        <% else %>
          <.link navigate={~p"/users/register"} class="tabbar-link">
            <.icon name="hero-user-plus" class="size-5" /> Sign up
          </.link>
          <.link navigate={~p"/users/log-in"} class="tabbar-link">
            <.icon name="hero-user" class="size-5" /> Log in
          </.link>
        <% end %>
      </nav>
    </div>

    <.shortcuts />
    <.flash_group flash={@flash} />
    """
  end

  defp current(active, active), do: "page"
  defp current(_active, _entry), do: nil

  defp theme_button(assigns) do
    ~H"""
    <button
      type="button"
      data-theme-toggle
      class="btn btn-quiet btn-icon"
      title="Light or dark"
      aria-label="Light or dark"
    >
      <.icon name="hero-moon" class="if-light size-4.5" />
      <.icon name="hero-sun" class="if-dark size-4.5" />
    </button>
    """
  end

  attr :user, :map, required: true

  defp account_menu(assigns) do
    ~H"""
    <details id="account-menu" data-menu>
      <summary class="rounded-full" aria-label="Your account">
        <.avatar
          avatar_url={@user.profile.avatar_url}
          display_name={@user.profile.display_name}
          size="size-9"
        />
      </summary>
      <div class="menu min-w-64">
        <p class="px-3 pt-2 pb-1.5 font-semibold truncate max-w-64">{@user.profile.display_name}</p>
        <hr />
        <.link navigate={~p"/profile/#{@user.id}"} class="menu-item" data-menu-close>
          <.icon name="hero-user" class="size-4.5 text-ink-3" /> Your profile
        </.link>
        <.link navigate={~p"/users/settings"} class="menu-item" data-menu-close>
          <.icon name="hero-cog-6-tooth" class="size-4.5 text-ink-3" /> Settings
        </.link>
        <button type="button" data-theme-toggle class="menu-item">
          <.icon name="hero-moon" class="if-light size-4.5 text-ink-3" />
          <.icon name="hero-sun" class="if-dark size-4.5 text-ink-3" />
          <span class="if-light">Dark theme</span>
          <span class="if-dark">Light theme</span>
        </button>
        <label class="menu-item">
          <.icon name="hero-play-circle" class="size-4.5 text-ink-3" />
          <span class="flex-1">Play as I scroll</span>
          <input
            type="checkbox"
            id="pref-autoplay"
            data-pref="autoplay"
            phx-update="ignore"
            class="switch"
          />
        </label>
        <button type="button" data-install data-menu-close class="menu-item if-installable">
          <.icon name="hero-arrow-down-on-square" class="size-4.5 text-ink-3" /> Install Khenes
        </button>
        <button
          type="button"
          data-dialog-open="shortcuts"
          data-menu-close
          class="menu-item hidden md:flex"
        >
          <.icon name="hero-command-line" class="size-4.5 text-ink-3" /> Keyboard shortcuts
        </button>
        <hr />
        <.link href={~p"/users/log-out"} method="delete" class="menu-item">
          <.icon name="hero-arrow-right-start-on-rectangle" class="size-4.5 text-ink-3" /> Log out
        </.link>
      </div>
    </details>
    """
  end

  # The keys themselves are in assets/js/ui/keys.js.
  @shortcuts [
    {"Reading",
     [
       {"J, K", "Next post, previous post"},
       {"L", "Heart it"},
       {"T", "Give it a torch"},
       {"C", "Comments"},
       {"S", "Share"}
     ]},
    {"Listening",
     [
       {"Space", "Play or pause"},
       {"← →", "Back or forward 15 seconds"}
     ]},
    {"Going places",
     [
       {"G then F", "Feed"},
       {"G then L", "Live now"},
       {"G then N", "Notifications"},
       {"G then P", "Your profile"},
       {"G then G", "Go live"},
       {"N", "Write something"},
       {"M", "Mute, while you are live"}
     ]}
  ]

  defp shortcuts(assigns) do
    assigns = assign(assigns, :groups, @shortcuts)

    ~H"""
    <.dialog id="shortcuts" title="Keyboard shortcuts">
      <div class="grid sm:grid-cols-2 gap-x-8 gap-y-6 text-sm">
        <div :for={{title, keys} <- @groups}>
          <h3 class="label">{title}</h3>
          <dl class="rows">
            <div :for={{key, what} <- keys} class="flex justify-between gap-4 py-2">
              <dt class="text-ink-2">{what}</dt>
              <dd class="font-semibold whitespace-nowrap">{key}</dd>
            </div>
          </dl>
        </div>
      </div>
    </.dialog>
    """
  end

  @doc """
  Shows the flash group with standard titles and content.
  """
  attr :flash, :map, required: true, doc: "the map of flash messages"
  attr :id, :string, default: "flash-group", doc: "the optional id of flash container"

  def flash_group(assigns) do
    ~H"""
    <div
      id={@id}
      aria-live="polite"
      class="fixed z-50 inset-x-4 top-[calc(var(--masthead)+var(--strip)+0.75rem)] md:left-auto md:right-6 md:w-96 space-y-2 pointer-events-none"
    >
      <.flash kind={:info} flash={@flash} />
      <.flash kind={:error} flash={@flash} />

      <.flash
        id="client-error"
        kind={:error}
        title={gettext("You're offline")}
        phx-disconnected={
          show(".phx-client-error #client-error")
          |> JS.remove_attribute("hidden", to: ".phx-client-error #client-error")
        }
        phx-connected={hide("#client-error") |> JS.set_attribute({"hidden", ""})}
        hidden
      >
        {gettext("Trying to reconnect")}
      </.flash>

      <.flash
        id="server-error"
        kind={:error}
        title={gettext("Something went wrong")}
        phx-disconnected={
          show(".phx-server-error #server-error")
          |> JS.remove_attribute("hidden", to: ".phx-server-error #server-error")
        }
        phx-connected={hide("#server-error") |> JS.set_attribute({"hidden", ""})}
        hidden
      >
        {gettext("Trying to reconnect")}
      </.flash>
    </div>
    """
  end
end
