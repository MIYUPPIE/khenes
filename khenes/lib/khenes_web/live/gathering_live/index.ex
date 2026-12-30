defmodule KhenesWeb.GatheringLive.Index do
  @moduledoc "Browse Gatherings that are live right now — the 'Join Gathering' destination."

  use KhenesWeb, :live_view

  alias Khenes.Gatherings

  @impl true
  def mount(_params, _session, socket) do
    {:ok, assign(socket, :gatherings, Gatherings.list_live())}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} active={:live}>
      <div class="mx-auto max-w-2xl">
        <.page_header title="Live now" subtitle="Rooms broadcasting at this moment.">
          <:actions>
            <.link navigate={~p"/gatherings/new"} class="btn btn-primary btn-sm">
              <.icon name="hero-microphone" /> Go live
            </.link>
          </:actions>
        </.page_header>

        <.empty_state :if={@gatherings == []} title="No one is live right now.">
          Be the first to start a Gathering and go live with your voice from your browser.
          <:actions>
            <.link navigate={~p"/gatherings/new"} class="btn">Start broadcasting</.link>
          </:actions>
        </.empty_state>

        <div :if={@gatherings != []} class="rows">
          <.link
            :for={gathering <- @gatherings}
            navigate={~p"/gatherings/#{gathering.id}"}
            class="row"
          >
            <.avatar
              avatar_url={gathering.user.profile.avatar_url}
              display_name={gathering.user.profile.display_name}
              size="size-14"
            />
            <span class="flex-1 min-w-0">
              <span class="live">Live</span>
              <span class="row-title heading block truncate">{gathering.title}</span>
              <span class="meta block truncate">{gathering.user.profile.display_name}</span>
            </span>
            <span class="btn btn-sm shrink-0">Join</span>
          </.link>
        </div>
      </div>
    </Layouts.app>
    """
  end
end
