defmodule KhenesWeb.PostLive.Actions do
  @moduledoc """
  What you can do with a post: heart, torch, comment, share.

  A component with a state of its own, because posts sit in a stream: the page
  does not keep them, so it could not draw one again to change a number. Pages
  pass on what others do with

      send_update(Actions, id: "actions-" <> post_id, counts: counts)
  """

  use KhenesWeb, :live_component

  alias Khenes.Posts

  @impl true
  def update(%{counts: counts}, socket),
    do: {:ok, update(socket, :engagement, &Map.merge(&1, counts))}

  def update(assigns, socket) do
    {:ok, socket |> assign(assigns) |> assign_new(:comments, fn -> :dialog end)}
  end

  @impl true
  def handle_event("react", %{"kind" => kind}, socket) when kind in ~w(heart torch) do
    case socket.assigns do
      %{viewer: nil} ->
        {:noreply, push_navigate(socket, to: ~p"/users/log-in")}

      %{viewer: viewer, post: post} ->
        :ok = Posts.toggle_reaction(viewer.id, post.id, String.to_existing_atom(kind))

        {:noreply,
         assign(socket, :engagement, Posts.engagement_for([post.id], viewer.id)[post.id])}
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class={["flex items-center gap-1 -mx-3", @class]}>
      <.reaction
        kind="heart"
        name="Heart"
        icon="hero-heart"
        solid="hero-heart-solid"
        on?={@engagement.hearted?}
        count={@engagement.heart_count}
        post={@post}
        target={@myself}
      />
      <.reaction
        kind="torch"
        name="Torch"
        icon="hero-fire"
        solid="hero-fire-solid"
        on?={@engagement.torched?}
        count={@engagement.torch_count}
        post={@post}
        target={@myself}
      />
      <button
        :if={@comments == :dialog}
        type="button"
        id={"comment-button-#{@post.id}"}
        class="react"
        aria-label="Comments"
        data-comments
        data-dialog-open="comments"
        phx-click={JS.push("comments", value: %{id: @post.id})}
      >
        <.comment_count count={@engagement.comment_count} />
      </button>
      <a
        :if={@comments == :page}
        id={"comment-button-#{@post.id}"}
        class="react"
        aria-label="Comments"
        data-comments
        href="#comments"
        phx-click={JS.focus(to: "#comments [name=body]")}
      >
        <.comment_count count={@engagement.comment_count} />
      </a>
      <button
        type="button"
        data-share={~p"/posts/#{@post.id}"}
        data-share-title={headline(@post)}
        class="react ml-auto"
        aria-label="Share"
      >
        <.icon name="hero-arrow-up-on-square" class="size-5" />
        <span class="hidden sm:inline">Share</span>
      </button>
    </div>
    """
  end

  attr :kind, :string, required: true
  attr :name, :string, required: true
  attr :icon, :string, required: true
  attr :solid, :string, required: true
  attr :on?, :boolean, required: true
  attr :count, :integer, required: true
  attr :post, :any, required: true
  attr :target, :any, required: true

  # The press shows at once (ui/press.js); this has the last word.
  defp reaction(assigns) do
    ~H"""
    <button
      type="button"
      id={"#{@kind}-#{@post.id}"}
      class="react"
      data-flip
      phx-click="react"
      phx-value-kind={@kind}
      phx-target={@target}
      aria-pressed={to_string(@on?)}
      aria-label={@name}
    >
      <span data-icon>
        <.icon name={@icon} class="when-off size-5" />
        <.icon name={@solid} class="when-on size-5" />
      </span>
      <span data-count class="tabular-nums">{some(@count)}</span>
    </button>
    """
  end

  attr :count, :integer, required: true

  defp comment_count(assigns) do
    ~H"""
    <.icon name="hero-chat-bubble-left" class="size-5" />
    <span data-count class="tabular-nums">{some(@count)}</span>
    """
  end

  # Nobody is told that nobody has reacted.
  defp some(0), do: ""
  defp some(count), do: count
end
