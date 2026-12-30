defmodule KhenesWeb.PostLive.Comments do
  @moduledoc """
  The conversation under a post, latest first in the document. On the post's own
  page it reads down from there, below the box you write in; in the dialog over
  a feed (`layout: :dialog`) it is turned over, so the latest sits by the box at
  the bottom.

  The page is subscribed to the post and passes on what others do:

      send_update(Comments, id: "comments-" <> post_id, added: comment)
      send_update(Comments, id: "comments-" <> post_id, deleted: comment)
  """

  use KhenesWeb, :live_component

  alias Khenes.Posts

  @page 20

  @impl true
  def update(%{added: comment}, socket),
    do: {:ok, stream_insert(socket, :comments, comment, at: 0)}

  def update(%{deleted: comment}, socket), do: {:ok, stream_delete(socket, :comments, comment)}

  def update(assigns, socket) do
    if socket.assigns[:post_id] do
      {:ok, assign(socket, assigns)}
    else
      {:ok, socket |> assign(assigns) |> assign(error: nil) |> stream(:comments, []) |> load(nil)}
    end
  end

  defp load(socket, last) do
    comments = Posts.list_comments(socket.assigns.post_id, after: last, limit: @page)

    socket
    |> stream(:comments, comments)
    |> assign(last: List.last(comments), more?: length(comments) == @page)
  end

  @impl true
  def handle_event("comment", %{"body" => body}, %{assigns: %{viewer: viewer}} = socket)
      when viewer != nil do
    case Posts.add_comment(viewer.id, socket.assigns.post_id, body) do
      {:ok, comment} ->
        {:noreply,
         socket
         |> assign(:error, nil)
         |> stream_insert(:comments, comment, at: 0)
         |> push_event("reset", %{id: form_id(socket.assigns)})}

      {:error, _changeset} ->
        {:noreply, assign(socket, :error, "Write something first, up to 2000 characters.")}
    end
  end

  def handle_event("delete", %{"id" => id}, %{assigns: %{viewer: viewer}} = socket)
      when viewer != nil do
    case Posts.delete_comment(viewer.id, id) do
      {:ok, comment} -> {:noreply, stream_delete(socket, :comments, comment)}
      {:error, :not_found} -> {:noreply, socket}
    end
  end

  def handle_event("earlier", _params, socket), do: {:noreply, load(socket, socket.assigns.last)}

  @impl true
  def render(assigns) do
    ~H"""
    <div class="flex flex-col">
      <div class={if @layout == :dialog, do: "order-last pt-4 border-t border-rule", else: "pb-2"}>
        <form
          :if={@viewer}
          id={form_id(assigns)}
          phx-submit="comment"
          phx-target={@myself}
          class="flex items-center gap-2"
        >
          <.avatar
            avatar_url={@viewer.profile.avatar_url}
            display_name={@viewer.profile.display_name}
            size="size-9 hidden sm:block"
          />
          <input
            type="text"
            name="body"
            placeholder="Write a comment"
            aria-label="Write a comment"
            autocomplete="off"
            enterkeyhint="send"
            maxlength="2000"
            required
            class="field flex-1 min-w-0"
          />
          <button type="submit" class="btn btn-icon-lg" aria-label="Post">
            <.icon name="hero-paper-airplane" class="size-5" />
          </button>
        </form>
        <p :if={@error} class="mt-2 text-sm text-red" role="alert">{@error}</p>
        <p :if={!@viewer} class="note">
          <.link navigate={~p"/users/log-in"} class="link">Log in</.link>
          or <.link navigate={~p"/users/register"} class="link">create an account</.link>
          to say something.
        </p>
      </div>

      <div class={[
        "flex",
        if(@layout == :dialog,
          do: "flex-col-reverse max-h-[55dvh] min-h-32 overflow-y-auto overscroll-contain",
          else: "flex-col"
        )
      ]}>
        <div
          id={"#{@id}-list"}
          phx-update="stream"
          class={["flex", if(@layout == :dialog, do: "flex-col-reverse", else: "flex-col")]}
          role="log"
          aria-label="Comments"
        >
          <p id={"#{@id}-empty"} class="hidden only:block meta py-6">
            Nobody has said anything yet.
          </p>
          <div
            :for={{dom_id, comment} <- @streams.comments}
            id={dom_id}
            data-comment
            class="flex items-start gap-3 py-3 text-sm"
          >
            <.link navigate={~p"/profile/#{comment.user_id}"} tabindex="-1" aria-hidden="true">
              <.avatar
                avatar_url={comment.user.profile.avatar_url}
                display_name={comment.user.profile.display_name}
                size="size-9"
              />
            </.link>
            <div class="flex-1 min-w-0">
              <p>
                <.link
                  navigate={~p"/profile/#{comment.user_id}"}
                  class="font-semibold hover:text-red"
                >{comment.user.profile.display_name}</.link>
                <span :if={comment.user_id == @author_id} class="tag">Author</span>
                <span class="meta ml-1"><.time at={comment.inserted_at} /></span>
              </p>
              <.words text={comment.body} class="mt-0.5 leading-relaxed" />
            </div>
            <%!-- Opens in place. A menu over a list that scrolls would be cut off. --%>
            <details
              :if={may_delete?(assigns, comment)}
              id={"menu-#{comment.id}"}
              data-menu
              class="text-right"
            >
              <summary
                class="btn btn-quiet btn-icon -mt-1.5 -mr-2"
                aria-label="More about this comment"
              >
                <.icon name="hero-ellipsis-horizontal" class="size-5" />
              </summary>
              <button
                type="button"
                id={"delete-#{comment.id}"}
                phx-click="delete"
                phx-value-id={comment.id}
                phx-target={@myself}
                class="btn btn-sm mt-1"
              >
                Delete
              </button>
            </details>
          </div>
        </div>

        <button
          :if={@more?}
          type="button"
          id={"#{@id}-earlier"}
          phx-click="earlier"
          phx-target={@myself}
          class="link self-start py-2 text-sm"
        >
          Earlier comments
        </button>
      </div>
    </div>
    """
  end

  defp form_id(%{post_id: id}), do: "comment-form-#{id}"

  defp may_delete?(%{viewer: nil}, _comment), do: false

  defp may_delete?(%{viewer: %{id: id}} = assigns, comment),
    do: id in [comment.user_id, assigns.author_id]
end
