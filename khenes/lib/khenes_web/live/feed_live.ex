defmodule KhenesWeb.FeedLive do
  @moduledoc """
  Home: who is live and who will be, what you were listening to, and what your
  people posted.

  The posts and everything about them come from `KhenesWeb.PostLive.List`, the
  rooms from `KhenesWeb.OnAir`. A visitor sees what everyone shares, and so does
  someone whose people have not posted anything yet.
  """

  use KhenesWeb, :live_view

  alias Khenes.{Listening, Posts, Social}
  alias KhenesWeb.{ComingUp, OnAir}
  alias KhenesWeb.PostLive.{Composer, List}

  @most_rooms 3
  @most_plans 3

  @impl true
  def mount(_params, _session, socket) do
    scope = socket.assigns.current_scope
    user = scope && scope.user
    source = Posts.feed_source(user && user.id)

    {:ok,
     socket
     |> assign(
       page_title: "Feed",
       user: user,
       everyone?: source == :everyone,
       composing: Composer.reopen(socket),
       continue: if(user, do: Listening.in_progress(user.id), else: []),
       suggested: Social.suggest_for(user && user.id),
       clung: MapSet.new()
     )
     |> ComingUp.follow(source, viewer: user, limit: @most_plans + 1)
     |> OnAir.follow(people(source))
     |> List.start(source, viewer: user, topic: user && user.id)}
  end

  defp people({:people, ids}), do: ids
  defp people(:everyone), do: []

  @impl true
  def handle_event("cling", _params, %{assigns: %{user: nil}} = socket),
    do: {:noreply, push_navigate(socket, to: ~p"/users/log-in")}

  def handle_event("cling", %{"id" => id}, %{assigns: %{user: user}} = socket) do
    clings? = Social.toggle_cling(user.id, id)
    change = if clings?, do: &MapSet.put(&1, id), else: &MapSet.delete(&1, id)
    source = Posts.feed_source(user.id)

    {:noreply,
     socket
     |> update(:clung, change)
     |> assign(:everyone?, source == :everyone)
     |> List.stale(source)}
  end

  def handle_event("forget", %{"id" => id}, %{assigns: %{user: user}} = socket) do
    if user, do: Listening.forget(user.id, id)
    {:noreply, update(socket, :continue, &Enum.reject(&1, fn {post, _ms} -> post.id == id end))}
  end

  @impl true
  def handle_info(_message, socket), do: {:noreply, socket}

  # ── Render ────────────────────────────────────────────────────────────

  @impl true
  def render(assigns) do
    assigns = assign(assigns, most_rooms: @most_rooms, most_plans: @most_plans)

    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} active={:feed}>
      <.page_header
        :if={!@user}
        title="What people are sharing"
        subtitle="Tidings, photos and recordings, latest first."
      />
      <h1 :if={@user} class="sr-only">Your feed</h1>

      <section :if={@on_air != []} id="on-air" class="pb-8" aria-labelledby="on-air-title">
        <div class="flex items-baseline justify-between gap-4 pb-3">
          <h2 id="on-air-title" class="heading">Live now</h2>
          <.link
            :if={length(@on_air) > @most_rooms}
            navigate={~p"/gatherings"}
            class="link text-sm"
          >
            All {length(@on_air)} rooms
          </.link>
        </div>
        <div class="rows">
          <.room_row :for={room <- Enum.take(@on_air, @most_rooms)} room={room} />
        </div>
      </section>

      <section
        :if={@coming_up != []}
        id="coming-up"
        class="pb-8"
        aria-labelledby="coming-up-title"
      >
        <div class="flex items-baseline justify-between gap-4 pb-3">
          <h2 id="coming-up-title" class="heading">Coming up</h2>
          <.link
            :if={length(@coming_up) > @most_plans}
            navigate={~p"/gatherings#coming-up"}
            class="link text-sm"
          >
            All of them
          </.link>
        </div>
        <div class="rows">
          <.plan_row :for={plan <- Enum.take(@coming_up, @most_plans)} plan={plan} viewer={@user} />
        </div>
      </section>

      <.live_component
        :if={@user}
        module={Composer}
        id="composer-live"
        viewer={@user}
        open={@composing}
      />

      <section :if={@continue != []} id="continue" class="pt-8" aria-labelledby="continue-title">
        <h2 id="continue-title" class="heading pb-3">Pick up where you left off</h2>
        <div class="rows">
          <.recording_row
            :for={{post, at_ms} <- @continue}
            id={"continue-#{post.id}"}
            post={post}
            at_ms={at_ms}
          >
            <button
              type="button"
              id={"forget-#{post.id}"}
              phx-click="forget"
              phx-value-id={post.id}
              class="btn btn-quiet btn-icon -mr-2"
              title="Take it off this list"
              aria-label={"Take #{title(post)} off this list"}
            >
              <.icon name="hero-x-mark" class="size-5" />
            </button>
          </.recording_row>
        </div>
      </section>

      <p :if={@user && @everyone? && @list.count > 0} id="everyone" class="note mt-8">
        This is what everyone shares. Cling to a few people and it becomes your own.
      </p>

      <List.posts list={@list} posts={@streams.posts} label="Feed">
        <:empty>
          <.empty_state title="Nobody has posted anything yet.">
            {if @user,
              do: "Be the first. Write a tiding, or record one with your own voice.",
              else: "Create an account and be the first to share something."}
          </.empty_state>
        </:empty>
        <:end_of_list>
          <p id="caught-up" class="py-8 text-center text-ink-2">
            You've seen it all. {if @on_air == [], do: "Why not go live?"}
          </p>
          <div class="lg:hidden">
            <.suggestions id="more-people" people={@suggested} clung={@clung} />
          </div>
        </:end_of_list>
      </List.posts>

      <:aside :if={@suggested != [] or !@user}>
        <section :if={!@user} class="panel">
          <h2 class="heading">Hear the people you care about</h2>
          <p class="mt-2 text-sm leading-relaxed text-ink-2">
            Cling to them and you'll know the moment they go live.
          </p>
          <.link navigate={~p"/users/register"} class="btn btn-primary w-full mt-4">
            Create account
          </.link>
        </section>
        <.suggestions id="people" people={@suggested} clung={@clung} />
      </:aside>
    </Layouts.app>
    """
  end
end
