defmodule KhenesWeb.FeedLive do
  @moduledoc """
  The main feed: posts from everyone the current user clings to, newest
  first, live-updating as new posts land. Uses a LiveView stream so a
  long feed doesn't bloat memory.

  Reaction counts/flags for the whole page load in 2 queries via
  `Posts.reaction_summary_for/2` (see that function) rather than one
  query pair per card, and live in their own `@reactions` map keyed by
  post id so a toggle only touches that one card, not the whole stream.
  """

  use KhenesWeb, :live_view

  alias Khenes.Posts

  @impl true
  def mount(_params, _session, socket) do
    user = socket.assigns.current_scope && socket.assigns.current_scope.user
    user_id = user && user.id

    if connected?(socket) && user_id do
      Phoenix.PubSub.subscribe(Khenes.PubSub, "feed:#{user_id}")
      Phoenix.PubSub.subscribe(Khenes.PubSub, "user:#{user_id}:notifications")
    end

    posts = Posts.list_feed_for(user_id)
    post_ids = Enum.map(posts, & &1.id)

    {:ok,
     socket
     |> assign(:empty_feed?, posts == [])
     |> assign(:live_now, [])
     |> assign(:reactions, Posts.reaction_summary_for(post_ids, user_id))
     |> assign(:comment_counts, Posts.comment_counts_for(post_ids))
     |> assign(:comment_modal, nil)
     |> stream(:posts, posts)}
  end

  @impl true
  def handle_event("toggle_reaction", %{"kind" => kind, "post_id" => post_id}, socket) do
    case socket.assigns.current_scope && socket.assigns.current_scope.user do
      nil ->
        {:noreply, push_navigate(socket, to: ~p"/users/log-in")}

      user ->
        :ok = Posts.toggle_reaction(user.id, post_id, String.to_existing_atom(kind))
        summary = Posts.reaction_summary_for([post_id], user.id)

        {:noreply,
         socket
         |> assign(:reactions, Map.merge(socket.assigns.reactions, summary))
         |> stream_insert(:posts, Posts.get_post!(post_id))}
    end
  end

  def handle_event("open_comments", %{"post_id" => post_id}, socket) do
    {:noreply,
     assign(socket, :comment_modal, %{post_id: post_id, comments: Posts.list_comments(post_id)})}
  end

  def handle_event("close_comments", _params, socket) do
    {:noreply, assign(socket, :comment_modal, nil)}
  end

  def handle_event("add_comment", %{"post_id" => post_id, "body" => body}, socket) do
    case socket.assigns.current_scope && socket.assigns.current_scope.user do
      nil ->
        {:noreply, push_navigate(socket, to: ~p"/users/log-in")}

      user ->
        case Posts.add_comment(user.id, post_id, body) do
          {:ok, _comment} ->
            {:noreply,
             socket
             |> assign(:comment_modal, %{post_id: post_id, comments: Posts.list_comments(post_id)})
             |> update(:comment_counts, &Map.update(&1, post_id, 1, fn n -> n + 1 end))
             |> push_event("reset-comment-form", %{})}

          {:error, _changeset} ->
            {:noreply, put_flash(socket, :error, "Couldn't post that comment.")}
        end
    end
  end

  @impl true
  def handle_info({:new_post, post_id}, socket) do
    user_id =
      socket.assigns.current_scope && socket.assigns.current_scope.user &&
        socket.assigns.current_scope.user.id

    summary = Posts.reaction_summary_for([post_id], user_id)

    {:noreply,
     socket
     |> assign(:empty_feed?, false)
     |> assign(:reactions, Map.merge(socket.assigns.reactions, summary))
     |> update(:comment_counts, &Map.put(&1, post_id, 0))
     |> stream_insert(:posts, Posts.get_post!(post_id), at: 0)}
  end

  def handle_info({:gathering_live_notification, gathering_id, broadcaster_name, title}, socket) do
    banner = %{id: gathering_id, broadcaster_name: broadcaster_name, title: title}
    {:noreply, assign(socket, :live_now, [banner | socket.assigns.live_now])}
  end

  def handle_info(_msg, socket), do: {:noreply, socket}

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} active={:feed}>
      <div class="mx-auto max-w-2xl">
        <.page_header title="Feed" subtitle="Tidings, photos and recordings from your people.">
          <:actions>
            <.link
              navigate={
                if @current_scope, do: ~p"/profile/#{@current_scope.user.id}", else: ~p"/users/log-in"
              }
              class="btn btn-sm"
            >
              <.icon name="hero-pencil-square" /> Share tiding
            </.link>
          </:actions>
        </.page_header>

        <div :if={@live_now != []} class="space-y-2 pb-6">
          <.link
            :for={banner <- @live_now}
            navigate={~p"/gatherings/#{banner.id}"}
            class="note note-alert flex items-center gap-4"
          >
            <span class="flex-1 min-w-0">
              <span class="live">Live</span>
              <span class="block font-semibold truncate">
                {banner.broadcaster_name} is live now: {banner.title}
              </span>
            </span>
            <span class="btn btn-primary btn-sm shrink-0">Join room</span>
          </.link>
        </div>

        <div :if={!@empty_feed?} class="border-t border-rule"></div>
        <div id="feed" phx-update="stream">
          <div :for={{dom_id, post} <- @streams.posts} id={dom_id} class="border-b border-rule">
            <.feed_card
              post={post}
              navigate={~p"/posts/#{post.id}"}
              reactions={
                @reactions[post.id] ||
                  %{heart_count: 0, torch_count: 0, hearted?: false, torched?: false}
              }
              comment_count={@comment_counts[post.id] || 0}
            />
          </div>
        </div>

        <.empty_state :if={@empty_feed?} title="Your feed is quiet for now.">
          Cling to people to see their tidings, photos and Gatherings here as they happen.
          <:actions>
            <.link
              navigate={
                if @current_scope, do: ~p"/profile/#{@current_scope.user.id}", else: ~p"/users/log-in"
              }
              class="btn btn-primary"
            >
              Share a tiding while you wait
            </.link>
          </:actions>
        </.empty_state>
      </div>

      <.comment_modal
        post_id={@comment_modal && @comment_modal.post_id}
        comments={(@comment_modal && @comment_modal.comments) || []}
        current_scope={@current_scope}
      />
    </Layouts.app>
    """
  end
end
