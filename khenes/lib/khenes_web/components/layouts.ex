defmodule KhenesWeb.Layouts do
  @moduledoc """
  The one app shell: a masthead on wide screens, a masthead plus bottom tab
  bar on phones. Every page renders inside `app/1`.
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

  slot :inner_block, required: true

  def app(assigns) do
    assigns = assign(assigns, :unread, unread_count(assigns.current_scope))

    ~H"""
    <div class="min-h-screen flex flex-col">
      <header class="sticky top-0 z-30 bg-paper border-b border-rule">
        <div class="mx-auto max-w-5xl h-14 px-4 sm:px-6 flex items-center justify-between gap-4">
          <div class="flex items-center gap-8 h-full">
            <.link navigate={~p"/"} aria-label="Khenes home">
              <.logo />
            </.link>

            <nav class="hidden md:flex items-stretch gap-6 h-full" aria-label="Main">
              <.link navigate={~p"/feed"} class="nav-link" aria-current={current(@active, :feed)}>
                Feed
              </.link>
              <.link
                navigate={~p"/gatherings"}
                class="nav-link"
                aria-current={current(@active, :live)}
              >
                Live now
              </.link>
              <.link
                :if={@current_scope}
                navigate={~p"/notifications"}
                class="nav-link"
                aria-current={current(@active, :alerts)}
              >
                Notifications <span :if={@unread > 0} class="count">{badge(@unread)}</span>
              </.link>
              <.link
                :if={@current_scope}
                navigate={~p"/profile/#{@current_scope.user.id}"}
                class="nav-link"
                aria-current={current(@active, :profile)}
              >
                Profile
              </.link>
            </nav>
          </div>

          <div class="flex items-center gap-1">
            <button
              type="button"
              data-theme-toggle
              class="btn btn-quiet btn-icon"
              title="Toggle light and dark"
              aria-label="Toggle light and dark"
            >
              <.icon name="hero-sun" class="theme-icon-sun size-4.5" />
              <.icon name="hero-moon" class="theme-icon-moon size-4.5" />
            </button>

            <%= if @current_scope do %>
              <.link
                navigate={~p"/users/settings"}
                class="btn btn-quiet btn-icon"
                title="Settings"
                aria-label="Settings"
              >
                <.icon name="hero-cog-6-tooth" class="size-4.5" />
              </.link>
              <.link
                href={~p"/users/log-out"}
                method="delete"
                class="btn btn-quiet btn-icon"
                title="Log out"
                aria-label="Log out"
              >
                <.icon name="hero-arrow-right-start-on-rectangle" class="size-4.5" />
              </.link>
              <.link
                navigate={~p"/gatherings/new"}
                class="btn btn-primary btn-sm ml-2 hidden md:inline-flex"
              >
                <.icon name="hero-microphone" class="size-4" /> Go live
              </.link>
            <% else %>
              <.link navigate={~p"/users/log-in"} class="btn btn-quiet btn-sm">Log in</.link>
              <.link navigate={~p"/users/register"} class="btn btn-primary btn-sm">Sign up</.link>
            <% end %>
          </div>
        </div>
      </header>

      <main class="flex-1 w-full mx-auto max-w-5xl px-4 sm:px-6 py-8 sm:py-12">
        {render_slot(@inner_block)}
      </main>

      <footer class="border-t border-rule pb-24 md:pb-0">
        <div class="mx-auto max-w-5xl px-4 sm:px-6 py-6 flex flex-wrap items-center justify-between gap-3 meta">
          <span>&copy; {Date.utc_today().year} Khenes, the gathering place</span>
          <span class="flex gap-5">
            <.link navigate={~p"/gatherings"} class="hover:text-ink">Live now</.link>
            <.link navigate={~p"/feed"} class="hover:text-ink">Feed</.link>
          </span>
        </div>
      </footer>

      <nav
        class="md:hidden fixed inset-x-0 bottom-0 z-40 flex bg-paper border-t border-rule pb-[env(safe-area-inset-bottom)]"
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
          class="tabbar-link"
          aria-current={current(@active, :studio)}
        >
          <.icon name="hero-microphone" class="size-5" /> Go live
        </.link>
        <%= if @current_scope do %>
          <.link
            navigate={~p"/notifications"}
            class="tabbar-link"
            aria-current={current(@active, :alerts)}
          >
            <.icon name="hero-bell" class="size-5" /> Alerts
            <span :if={@unread > 0} class="count absolute top-1 left-1/2 ml-1">{badge(@unread)}</span>
          </.link>
          <.link
            navigate={~p"/profile/#{@current_scope.user.id}"}
            class="tabbar-link"
            aria-current={current(@active, :profile)}
          >
            <.icon name="hero-user" class="size-5" /> You
          </.link>
        <% else %>
          <.link navigate={~p"/users/log-in"} class="tabbar-link">
            <.icon name="hero-user" class="size-5" /> Log in
          </.link>
        <% end %>
      </nav>
    </div>

    <.flash_group flash={@flash} />
    """
  end

  defp current(active, active), do: "page"
  defp current(_active, _entry), do: nil

  defp unread_count(%{user: %{id: id}}), do: Khenes.Notifications.unread_count(id)
  defp unread_count(_), do: 0

  defp badge(n) when n > 99, do: "99+"
  defp badge(n), do: n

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
      class="fixed z-50 inset-x-4 bottom-20 md:inset-x-auto md:right-6 md:bottom-6 md:w-96 space-y-2"
    >
      <.flash kind={:info} flash={@flash} />
      <.flash kind={:error} flash={@flash} />

      <.flash
        id="client-error"
        kind={:error}
        title={gettext("We can't find the internet")}
        phx-disconnected={
          show(".phx-client-error #client-error")
          |> JS.remove_attribute("hidden", to: ".phx-client-error #client-error")
        }
        phx-connected={hide("#client-error") |> JS.set_attribute({"hidden", ""})}
        hidden
      >
        {gettext("Attempting to reconnect")}
      </.flash>

      <.flash
        id="server-error"
        kind={:error}
        title={gettext("Something went wrong!")}
        phx-disconnected={
          show(".phx-server-error #server-error")
          |> JS.remove_attribute("hidden", to: ".phx-server-error #server-error")
        }
        phx-connected={hide("#server-error") |> JS.set_attribute({"hidden", ""})}
        hidden
      >
        {gettext("Attempting to reconnect")}
      </.flash>
    </div>
    """
  end
end
