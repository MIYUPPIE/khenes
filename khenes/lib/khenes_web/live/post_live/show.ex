defmodule KhenesWeb.PostLive.Show do
  @moduledoc """
  The post detail view: full media (image gallery, audio player with
  waveform, or tiding text) and live Heart/Torch reactions.
  """

  use KhenesWeb, :live_view

  alias Khenes.{Posts, Profiles}

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    post = Posts.get_post!(id)
    viewer = current_viewer(socket)

    if connected?(socket) do
      Phoenix.PubSub.subscribe(Khenes.PubSub, "post:#{post.id}")
    end

    {:ok,
     socket
     |> assign(:post, post)
     # commenting needs the viewer to have a profile to be shown with
     |> assign(:viewer_profile, viewer && Profiles.get_or_create!(viewer))
     |> assign(:comments, Posts.list_comments(post.id))
     |> assign_reactions(post.id)}
  end

  defp assign_reactions(socket, post_id) do
    viewer = current_viewer(socket)
    counts = Posts.reaction_counts(post_id)

    socket
    |> assign(:heart_count, counts.heart)
    |> assign(:torch_count, counts.torch)
    |> assign(:hearted?, !!(viewer && Posts.reacted?(viewer.id, post_id, :heart)))
    |> assign(:torched?, !!(viewer && Posts.reacted?(viewer.id, post_id, :torch)))
  end

  defp current_viewer(socket),
    do: socket.assigns.current_scope && socket.assigns.current_scope.user

  @impl true
  def handle_event("toggle_reaction", %{"kind" => kind}, socket) do
    case current_viewer(socket) do
      nil ->
        {:noreply, push_navigate(socket, to: ~p"/users/log-in")}

      viewer ->
        :ok =
          Posts.toggle_reaction(viewer.id, socket.assigns.post.id, String.to_existing_atom(kind))

        {:noreply, assign_reactions(socket, socket.assigns.post.id)}
    end
  end

  def handle_event("open_comments", %{"post_id" => post_id}, socket) do
    {:noreply, assign(socket, :comments, Posts.list_comments(post_id))}
  end

  def handle_event("close_comments", _params, socket), do: {:noreply, socket}

  def handle_event("add_comment", %{"post_id" => post_id, "body" => body}, socket) do
    case current_viewer(socket) do
      nil ->
        {:noreply, push_navigate(socket, to: ~p"/users/log-in")}

      viewer ->
        case Posts.add_comment(viewer.id, post_id, body) do
          {:ok, _comment} ->
            {:noreply,
             socket
             |> assign(:comments, Posts.list_comments(post_id))
             |> push_event("reset-comment-form", %{})}

          {:error, _changeset} ->
            {:noreply, put_flash(socket, :error, "Couldn't post that comment.")}
        end
    end
  end

  @impl true
  def handle_info({:post_engagement, _post_id, _counts}, socket),
    do: {:noreply, assign_reactions(socket, socket.assigns.post.id)}

  def handle_info({:comment_added, comment}, socket),
    do: {:noreply, assign(socket, :comments, Posts.list_comments(comment.post_id))}

  def handle_info(_message, socket), do: {:noreply, socket}

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} active={:feed}>
      <article class="mx-auto max-w-2xl space-y-6">
        <.link navigate={~p"/feed"} class="link inline-flex items-center gap-1.5 text-sm">
          <.icon name="hero-arrow-left" /> Feed
        </.link>

        <header class="space-y-4">
          <h1 :if={@post.kind != :tiding} class="title">{headline(@post)}</h1>
          <div class="flex items-center gap-3">
            <.link navigate={~p"/profile/#{@post.user_id}"}>
              <.avatar
                avatar_url={@post.user.profile.avatar_url}
                display_name={@post.user.profile.display_name}
                size="size-11"
              />
            </.link>
            <p class="flex-1 min-w-0">
              <.link
                navigate={~p"/profile/#{@post.user_id}"}
                class="row-title block truncate hover:text-red"
              >
                {@post.user.profile.display_name}
              </.link>
              <span class="meta">{Calendar.strftime(@post.inserted_at, "%-d %B %Y")}</span>
            </p>
          </div>
        </header>

        <div :if={@post.kind == :image_set} class="space-y-4">
          <img :for={m <- @post.media} src={m.url} class="w-full rounded-lg bg-sunken" />
        </div>

        <div :if={@post.kind == :audio} class="border-y border-rule py-5">
          <canvas
            :if={@post.waveform}
            id={"waveform-#{@post.id}"}
            phx-hook=".WaveformPlayer"
            phx-update="ignore"
            data-peaks={Jason.encode!(@post.waveform)}
            data-src={audio_url(@post)}
            width="600"
            height="80"
            class="w-full h-20 cursor-pointer text-red"
          />
          <p :if={@post.waveform} class="meta mt-2">Tap the waveform to play or pause.</p>
          <audio :if={!@post.waveform} controls src={audio_url(@post)} class="w-full" />
          <script :type={Phoenix.LiveView.ColocatedHook} name=".WaveformPlayer">
            export default {
              mounted() {
                const ctx = this.el.getContext("2d");
                const peaks = JSON.parse(this.el.dataset.peaks || "[]");
                const audio = new Audio(this.el.dataset.src);
                this.audio = audio;

                const draw = () => {
                  const { width, height } = this.el;
                  ctx.clearRect(0, 0, width, height);
                  // the theme's red, read from the element so both themes work
                  ctx.fillStyle = getComputedStyle(this.el).color;
                  const barWidth = width / Math.max(peaks.length, 1);
                  const max = Math.max(...peaks, 1);
                  peaks.forEach((p, i) => {
                    const h = Math.max((p / max) * height, 3);
                    ctx.fillRect(i * barWidth, (height - h) / 2, Math.max(barWidth - 1, 1), h);
                  });
                };
                draw();
                this.themeObserver = new MutationObserver(draw);
                this.themeObserver.observe(document.documentElement, { attributeFilter: ["data-theme"] });

                this.el.addEventListener("click", () => {
                  if (audio.paused) audio.play(); else audio.pause();
                });
              },
              destroyed() {
                this.themeObserver?.disconnect();
                this.audio?.pause();
              }
            };
          </script>
        </div>

        <p
          :if={@post.kind == :tiding}
          class="font-serif text-2xl sm:text-3xl leading-snug whitespace-pre-line break-words"
          phx-no-format
        >{@post.body}</p>

        <div class="flex items-center gap-1 border-y border-rule py-2">
          <button
            type="button"
            phx-click="toggle_reaction"
            phx-value-kind="heart"
            class="react"
            aria-pressed={to_string(@hearted?)}
            aria-label="Heart"
          >
            <.icon name={if @hearted?, do: "hero-heart-solid", else: "hero-heart"} />
            <span>{@heart_count}</span>
          </button>
          <button
            type="button"
            phx-click="toggle_reaction"
            phx-value-kind="torch"
            class="react"
            aria-pressed={to_string(@torched?)}
            aria-label="Torch"
          >
            <.icon name={if @torched?, do: "hero-fire-solid", else: "hero-fire"} />
            <span>{@torch_count}</span>
          </button>
          <.comment_button post_id={@post.id} count={length(@comments)} />
        </div>
      </article>

      <.comment_modal post_id={@post.id} comments={@comments} current_scope={@current_scope} />
    </Layouts.app>
    """
  end

  defp headline(%{kind: :tiding, body: body}), do: body
  defp headline(%{title: title}) when is_binary(title) and title != "", do: title
  defp headline(%{kind: :audio}), do: "Untitled recording"
  defp headline(%{kind: :image_set}), do: "Untitled post"

  defp audio_url(%{media: media}) do
    Enum.find_value(media, fn m -> m.kind == :audio && m.url end)
  end
end
