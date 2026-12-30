defmodule KhenesWeb.PostLive.List do
  @moduledoc """
  A list of posts that keeps going and stays true while it is read: the feed,
  and someone's profile.

  `start/3` sets it up in `mount/3` and from then on it handles its own events
  and messages (through lifecycle hooks). The page renders `posts/1`. It keeps
  `@list` and `@streams.posts`.

  New posts from other people never push down what someone is reading; they wait
  behind a button at the top. One's own appear at once.
  """

  use KhenesWeb, :html

  import Phoenix.LiveView

  alias Khenes.{Plans, Posts}
  alias KhenesWeb.PostLive.{Actions, Comments}

  @page 15
  # Someone who comes back gets their list back as long as it was, up to this.
  @most 200

  @doc """
  `source` is what `Khenes.Posts.list_feed/2` takes. Options:

    * `:viewer` is whoever is looking, or `nil`
    * `:topic` is whose feed announces new posts here
    * `:kind` keeps to recordings, photos or tidings
  """
  def start(socket, source, opts) do
    viewer = opts[:viewer]

    if connected?(socket) && opts[:topic],
      do: Phoenix.PubSub.subscribe(Khenes.PubSub, "feed:#{opts[:topic]}")

    before = connected?(socket) && get_connect_params(socket)["posts"]
    before = if is_integer(before), do: before, else: 0

    socket
    |> assign(:list, %{
      source: source,
      kind: opts[:kind],
      viewer: viewer,
      following: MapSet.new(),
      last: nil,
      more?: false,
      count: 0,
      fresh: [],
      stale?: false,
      comments_on: nil,
      deleting: nil
    })
    |> stream_configure(:posts, dom_id: &"post-#{&1.id}")
    |> stream(:posts, [])
    |> load(before |> max(@page) |> min(@most))
    |> attach_hook(:post_list, :handle_event, &event/3)
    |> attach_hook(:post_list, :handle_info, &info/2)
  end

  @doc "Starts the list again: another kind, or someone new in it."
  def restart(socket, changes \\ %{}) do
    socket
    |> put(Map.merge(%{last: nil, count: 0, fresh: [], stale?: false}, changes))
    |> stream(:posts, [], reset: true)
    |> load(@page)
  end

  @doc "There is something to see that this list does not have yet."
  def stale(socket, source), do: put(socket, %{source: source, stale?: true})

  defp load(%{assigns: %{list: list}} = socket, limit) do
    posts = Posts.list_feed(list.source, after: list.last, limit: limit, kind: list.kind)

    socket
    |> follow(posts)
    |> put(%{
      last: List.last(posts) || list.last,
      more?: length(posts) == limit,
      count: list.count + length(posts)
    })
    |> stream(:posts, with_engagement(posts, list.viewer))
  end

  defp with_engagement(posts, viewer) do
    viewer_id = viewer && viewer.id
    engagement = Posts.engagement_for(Enum.map(posts, & &1.id), viewer_id)
    planned = for %{kind: :gathering, gathering_id: id} when id != nil <- posts, do: id
    going = Plans.going(planned, viewer_id)

    for post <- posts do
      %{
        id: post.id,
        post: post,
        engagement: Map.put(engagement[post.id], :going, going[post.gathering_id])
      }
    end
  end

  # Each post says for itself what happens to it.
  defp follow(socket, posts) do
    new = posts |> MapSet.new(& &1.id) |> MapSet.difference(socket.assigns.list.following)

    if connected?(socket),
      do: Enum.each(new, &Phoenix.PubSub.subscribe(Khenes.PubSub, "post:#{&1}"))

    put(socket, %{following: MapSet.union(socket.assigns.list.following, new)})
  end

  defp put(socket, changes), do: update(socket, :list, &Map.merge(&1, changes))

  # ── What someone does ─────────────────────────────────────────────────

  defp event("more", _params, socket) do
    if socket.assigns.list.more?, do: {:halt, load(socket, @page)}, else: {:halt, socket}
  end

  defp event("show_fresh", _params, socket), do: {:halt, restart(socket)}

  defp event("comments", %{"id" => id}, socket) do
    if id in socket.assigns.list.following,
      do: {:halt, put(socket, %{comments_on: Posts.get_post(id)})},
      else: {:halt, socket}
  end

  defp event("close_comments", _params, socket), do: {:halt, put(socket, %{comments_on: nil})}
  defp event("ask_delete", %{"id" => id}, socket), do: {:halt, put(socket, %{deleting: id})}

  defp event("delete_post", _params, %{assigns: %{list: list}} = socket) do
    if list.viewer && list.deleting, do: Posts.delete_post(list.viewer.id, list.deleting)
    {:halt, put(socket, %{deleting: nil})}
  end

  defp event(_event, _params, socket), do: {:cont, socket}

  # ── What others do ────────────────────────────────────────────────────

  defp info({:new_post, id}, %{assigns: %{list: list}} = socket) do
    post = Posts.get_post(id)

    cond do
      post == nil or not belongs?(post, list) -> {:halt, socket}
      list.viewer && post.user_id == list.viewer.id -> {:halt, insert(socket, post)}
      true -> {:halt, put(socket, %{fresh: [post | list.fresh]})}
    end
  end

  defp info({:post_engagement, id, counts}, socket) do
    send_update(Actions, id: "actions-#{id}", counts: counts)
    {:halt, socket}
  end

  defp info({:comment_added, comment}, socket) do
    if talking?(socket, comment),
      do: send_update(Comments, id: "comments-#{comment.post_id}", added: comment)

    {:halt, socket}
  end

  defp info({:comment_deleted, comment}, socket) do
    if talking?(socket, comment),
      do: send_update(Comments, id: "comments-#{comment.post_id}", deleted: comment)

    {:halt, socket}
  end

  # A planned Gathering was moved, is on the air, is over.
  defp info({:post_changed, id}, %{assigns: %{list: list}} = socket) do
    post = if id in list.following, do: Posts.get_post(id)

    if post do
      [item] = with_engagement([post], list.viewer)
      {:halt, stream_insert(socket, :posts, item, update_only: true)}
    else
      {:halt, socket}
    end
  end

  defp info({:post_deleted, id}, %{assigns: %{list: list}} = socket) do
    Phoenix.PubSub.unsubscribe(Khenes.PubSub, "post:#{id}")

    {:halt,
     socket
     |> put(%{count: list.count - 1, following: MapSet.delete(list.following, id)})
     |> stream_delete_by_dom_id(:posts, "post-#{id}")}
  end

  defp info(_message, socket), do: {:cont, socket}

  defp insert(socket, post) do
    [item] = with_engagement([post], socket.assigns.list.viewer)

    socket
    |> follow([post])
    |> put(%{count: socket.assigns.list.count + 1})
    |> stream_insert(:posts, item, at: 0)
  end

  defp belongs?(post, %{kind: kind, source: source}) do
    kind in [nil, post.kind] and
      case source do
        :everyone -> true
        {:people, ids} -> post.user_id in ids
      end
  end

  defp talking?(%{assigns: %{list: %{comments_on: %{id: id}}}}, comment),
    do: comment.post_id == id

  defp talking?(_socket, _comment), do: false

  # ── Render ────────────────────────────────────────────────────────────

  attr :list, :map, required: true
  attr :posts, :any, required: true, doc: "the :posts stream"
  attr :label, :string, default: "Posts"
  slot :empty, required: true, doc: "what to say when there are none"
  slot :end_of_list, doc: "what comes after the last one"

  def posts(assigns) do
    ~H"""
    <div class="sticky top-[calc(var(--masthead)+0.75rem)] z-20 h-0 flex justify-center" role="status">
      <button
        :if={@list.fresh != [] or @list.stale?}
        type="button"
        id="fresh"
        phx-click="show_fresh"
        data-to-top
        class="btn btn-primary btn-sm btn-round shrink-0"
      >
        <.icon name="hero-arrow-up" />
        {fresh(@list.fresh)}
      </button>
    </div>

    <div
      id="posts"
      phx-update="stream"
      phx-hook="Feed"
      data-more="more"
      data-playlist
      aria-label={@label}
    >
      <.post_card
        :for={{id, item} <- @posts}
        id={id}
        post={item.post}
        engagement={item.engagement}
        viewer={@list.viewer}
      />
    </div>

    <button
      :if={@list.more?}
      type="button"
      id="more"
      phx-click="more"
      class="btn btn-quiet w-full my-6"
    >
      Show more
    </button>
    <%= cond do %>
      <% @list.count == 0 -> %>
        {render_slot(@empty)}
      <% not @list.more? -> %>
        {render_slot(@end_of_list)}
      <% true -> %>
    <% end %>

    <.dialog id="comments" title="Comments" on_close={JS.push("close_comments")}>
      <.live_component
        :if={@list.comments_on}
        module={Comments}
        id={"comments-#{@list.comments_on.id}"}
        post_id={@list.comments_on.id}
        author_id={@list.comments_on.user_id}
        viewer={@list.viewer}
        layout={:dialog}
      />
      <p :if={!@list.comments_on} class="meta min-h-48">Getting the conversation…</p>
    </.dialog>

    <.confirm id="delete-post" title="Delete this post?" event="delete_post" yes="Delete">
      It disappears for everyone, with its comments and reactions. You can't get it back.
    </.confirm>
    """
  end

  defp fresh([]), do: "Update your feed"
  defp fresh([post]), do: "New from #{post.user.profile.display_name}"
  defp fresh(posts), do: "#{length(posts)} new posts"
end
