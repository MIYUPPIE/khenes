defmodule KhenesWeb.GatheringLive.Index do
  @moduledoc """
  The rooms that are live now, the ones that are planned, and recordings of the
  latest ones, so that there is always something to hear or to look forward to.
  """

  use KhenesWeb, :live_view

  alias Khenes.Posts
  alias KhenesWeb.{ComingUp, OnAir}

  @impl true
  def mount(_params, _session, socket) do
    scope = socket.assigns.current_scope
    user = scope && scope.user

    {:ok,
     socket
     |> assign(page_title: "Live now", user: user, replays: Posts.recent_replays())
     |> ComingUp.follow(:everyone, viewer: user, limit: 30)
     |> OnAir.follow()}
  end

  @impl true
  def handle_info(_message, socket), do: {:noreply, socket}

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} active={:live}>
      <div class="mx-auto max-w-2xl">
        <h1 class="title pb-6">Live now</h1>

        <div :if={@on_air != []} id="rooms" class="rows">
          <.room_row :for={room <- @on_air} room={room} />
        </div>

        <.empty_state :if={@on_air == []} title="No one is live right now.">
          Rooms appear here by themselves the moment they open. You can open one too: all it takes
          is this browser and your voice.
          <:actions>
            <.link navigate={~p"/gatherings/new"} class="btn btn-primary">
              <.icon name="hero-microphone" /> Go live
            </.link>
            <.link navigate={~p"/gatherings/new?when=later"} class="btn">
              <.icon name="hero-calendar" /> Plan one
            </.link>
          </:actions>
        </.empty_state>

        <section
          :if={@coming_up != []}
          id="coming-up"
          class="pt-10 scroll-mt-16"
          aria-labelledby="coming-up-title"
        >
          <h2 id="coming-up-title" class="heading pb-3">Coming up</h2>
          <div class="rows">
            <.plan_row :for={plan <- @coming_up} plan={plan} viewer={@user} />
          </div>
        </section>

        <section :if={@replays != []} id="replays" class="pt-10" aria-labelledby="replays-title">
          <h2 id="replays-title" class="heading pb-3">Hear what you missed</h2>
          <div class="rows" data-playlist>
            <.recording_row :for={post <- @replays} id={"replay-#{post.id}"} post={post} />
          </div>
        </section>
      </div>
    </Layouts.app>
    """
  end
end
