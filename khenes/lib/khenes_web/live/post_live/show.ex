defmodule KhenesWeb.PostLive.Show do
  @moduledoc """
  One post, with room for it: the whole text, every photo, or the recording with
  its transcript, and the conversation about it.
  """

  use KhenesWeb, :live_view

  alias Khenes.{Plans, Posts, Social, Transcripts}
  alias KhenesWeb.PostLive.{Actions, Comments}

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    post = Posts.get_post!(id)
    scope = socket.assigns.current_scope
    user = scope && scope.user

    if connected?(socket), do: Phoenix.PubSub.subscribe(Khenes.PubSub, "post:#{post.id}")

    {:ok,
     socket
     |> assign(
       page_title: headline(post),
       page_description: "By #{post.user.profile.display_name} on Khenes",
       page_image: picture(post),
       post: post,
       user: user,
       mine?: user != nil and user.id == post.user_id,
       clinging?: user != nil and Social.clinging?(user.id, post.user_id),
       engagement: Posts.engagement_for([post.id], user && user.id)[post.id],
       transcript: lines(post),
       more: if(post.kind == :audio, do: Posts.more_audio_from(post, 3), else: [])
     )
     |> assign_going()}
  end

  # Of the planned Gathering this post announces.
  defp assign_going(
         %{assigns: %{post: %{gathering_id: id, kind: :gathering}, user: user}} = socket
       )
       when id != nil,
       do: assign(socket, :going, Plans.going([id], user && user.id)[id])

  defp assign_going(socket), do: assign(socket, :going, nil)

  # What a link to it shows where it is shared.
  defp picture(%{kind: :image_set, media: [photo | _]}), do: photo.url
  defp picture(%{user: %{profile: profile}}), do: profile.avatar_url

  # The captions of a live room carry the times of the room, and so does the
  # recording made from it.
  defp lines(%{gathering_id: nil}), do: []
  defp lines(%{gathering_id: id}), do: Transcripts.list_for_gathering(id, :final)

  @impl true
  def handle_event("cling", _params, %{assigns: %{user: nil}} = socket),
    do: {:noreply, push_navigate(socket, to: ~p"/users/log-in")}

  def handle_event("cling", %{"id" => id}, %{assigns: %{user: user}} = socket),
    do: {:noreply, assign(socket, :clinging?, Social.toggle_cling(user.id, id))}

  def handle_event("remind", _params, %{assigns: %{user: nil}} = socket),
    do: {:noreply, push_navigate(socket, to: ~p"/users/log-in")}

  def handle_event("remind", %{"id" => id}, %{assigns: %{post: %{gathering_id: id}}} = socket) do
    Plans.toggle_reminder(id, {:user, socket.assigns.user.id})
    {:noreply, assign_going(socket)}
  end

  def handle_event("delete_post", _params, %{assigns: %{mine?: true}} = socket) do
    Posts.delete_post(socket.assigns.user.id, socket.assigns.post.id)
    {:noreply, gone(socket, "Your post is deleted.")}
  end

  @impl true
  def handle_info({:post_engagement, id, counts}, socket) do
    send_update(Actions, id: "actions-#{id}", counts: counts)
    {:noreply, socket}
  end

  def handle_info({:post_changed, id}, socket) do
    case Posts.get_post(id) do
      nil -> {:noreply, socket}
      post -> {:noreply, socket |> assign(:post, post) |> assign_going()}
    end
  end

  def handle_info({:comment_added, comment}, socket) do
    send_update(Comments, id: "comments-#{comment.post_id}", added: comment)
    {:noreply, socket}
  end

  def handle_info({:comment_deleted, comment}, socket) do
    send_update(Comments, id: "comments-#{comment.post_id}", deleted: comment)
    {:noreply, socket}
  end

  def handle_info({:post_deleted, _id}, %{assigns: %{mine?: false}} = socket),
    do: {:noreply, gone(socket, "That post was deleted.")}

  def handle_info(_message, socket), do: {:noreply, socket}

  defp gone(socket, why), do: socket |> put_flash(:info, why) |> push_navigate(to: ~p"/feed")

  # ── Render ────────────────────────────────────────────────────────────

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} active={:feed}>
      <div class="mx-auto max-w-2xl" data-playlist>
        <article id={"post-#{@post.id}"} data-card tabindex="-1" class="focus:outline-none">
          <div class="flex items-center gap-3">
            <.byline post={@post} class="flex-1" />
            <.cling_button
              :if={!@mine?}
              id="cling-author"
              user_id={@post.user_id}
              clinging?={@clinging?}
            />
            <button
              :if={@mine?}
              type="button"
              id="delete"
              data-dialog-open="delete-post"
              class="btn btn-quiet btn-sm"
            >
              <.icon name="hero-trash" /> Delete
            </button>
          </div>

          <%= case @post.kind do %>
            <% :tiding -> %>
              <.words
                text={@post.body}
                class={[
                  "mt-6 font-serif leading-relaxed",
                  if(String.length(@post.body) <= 280, do: "text-3xl leading-snug", else: "text-xl")
                ]}
              />
            <% :image_set -> %>
              <h1 :if={@post.title not in [nil, ""]} class="heading mt-6">{@post.title}</h1>
              <div class="mt-5 space-y-4" data-double-tap={"#heart-#{@post.id}"}>
                <img
                  :for={{photo, n} <- Enum.with_index(@post.media, 1)}
                  src={photo.url}
                  alt={alt(@post, n, length(@post.media))}
                  loading={if n > 1, do: "lazy", else: "eager"}
                  class="photo w-full min-h-40 object-contain rounded-lg bg-sunken"
                />
              </div>
            <% :audio -> %>
              {recording(assigns)}
            <% :gathering -> %>
              <div :if={@post.gathering} class="mt-6">
                <.announcement
                  id="about"
                  gathering={@post.gathering}
                  host={@post.user}
                  going={@going}
                  viewer={@user}
                />
              </div>
          <% end %>

          <div class="mt-6 py-1.5 border-y border-rule">
            <.live_component
              module={Actions}
              id={"actions-#{@post.id}"}
              post={@post}
              engagement={@engagement}
              viewer={@user}
              comments={:page}
              class={nil}
            />
          </div>
        </article>

        <section :if={@more != []} id="more-recordings" class="pt-10" aria-labelledby="more-title">
          <h2 id="more-title" class="heading pb-3">More from {@post.user.profile.display_name}</h2>
          <div class="rows">
            <.recording_row :for={post <- @more} id={"more-#{post.id}"} post={post} by?={false} />
          </div>
        </section>

        <section id="comments" class="pt-10 scroll-mt-20" aria-labelledby="comments-title">
          <h2 id="comments-title" class="heading pb-4">Comments</h2>
          <.live_component
            module={Comments}
            id={"comments-#{@post.id}"}
            post_id={@post.id}
            author_id={@post.user_id}
            viewer={@user}
            layout={:page}
          />
        </section>
      </div>

      <.confirm
        :if={@mine?}
        id="delete-post"
        title="Delete this post?"
        event="delete_post"
        yes="Delete"
      >
        It disappears for everyone, with its comments and reactions. You can't get it back.
      </.confirm>
    </Layouts.app>
    """
  end

  defp recording(assigns) do
    ~H"""
    <.playable of={@post} id="stage" data-stage class="mt-6">
      <h1 class="title">{title(@post)}</h1>
      <div class="mt-6 flex items-center gap-5">
        <.play_button title={title(@post)} size={:lg} />
        <div class="flex-1 min-w-0">
          <.scrubber post={@post} id="stage-wave" class="h-16" />
          <p class="meta mt-2 flex justify-between tabular-nums">
            <span data-time data-idle="0:00">0:00</span>
            <span>{format_duration(@post.duration_ms)}</span>
          </p>
        </div>
      </div>
      <div class="mt-3 flex items-center justify-between gap-4 min-h-9">
        <p id="heard-by" class="meta">{heard_by(@engagement.listener_count)}</p>
        <div class="while-current flex gap-1">
          <button
            :for={{by, name} <- [{-15, "Back 15 seconds"}, {15, "Forward 15 seconds"}]}
            type="button"
            data-skip={by}
            class="btn btn-sm tabular-nums"
            aria-label={name}
          >
            {if by > 0, do: "+#{by}", else: by} s
          </button>
          <button type="button" data-rate class="btn btn-sm w-16 tabular-nums" aria-label="Speed">
            1×
          </button>
        </div>
      </div>
    </.playable>

    <section :if={@transcript != []} class="mt-8" aria-labelledby="transcript-title">
      <div class="flex items-baseline justify-between gap-4 pb-3">
        <h2 id="transcript-title" class="heading">Read along</h2>
        <a
          id="download-transcript"
          href={~p"/gatherings/#{@post.gathering_id}/transcript.srt"}
          class="link text-sm"
        >
          Download (.srt)
        </a>
      </div>
      <div
        id="transcript"
        data-transcript={@post.id}
        class="well relative max-h-80 overflow-y-auto overscroll-contain"
        tabindex="0"
        aria-label="Transcript. Press a line to hear it."
      >
        <button
          :for={line <- @transcript}
          type="button"
          class="line-text leading-relaxed"
          data-at={line.start_ms / 1000}
        >
          {line.text}
        </button>
      </div>
    </section>
    """
  end
end
