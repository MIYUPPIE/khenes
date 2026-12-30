defmodule KhenesWeb.PostComponents do
  @moduledoc """
  Posts wherever they are listed: cards in a feed, rows on a profile, and
  their comments.
  """
  use Phoenix.Component

  use Phoenix.VerifiedRoutes,
    endpoint: KhenesWeb.Endpoint,
    router: KhenesWeb.Router,
    statics: KhenesWeb.static_paths()

  alias Phoenix.LiveView.JS

  import KhenesWeb.CoreComponents, only: [icon: 1, modal: 1, show_modal: 2]
  import KhenesWeb.KhenesComponents, only: [avatar: 1, format_duration: 1, time_ago: 1]

  attr :icon, :string, required: true
  attr :label, :string, required: true
  attr :rest, :global

  def action_pill(assigns) do
    ~H"""
    <button type="button" class="btn btn-sm" {@rest}>
      <.icon name={@icon} />
      {@label}
    </button>
    """
  end

  @doc """
  A single compact profile row: icon + title + muted meta.
  """
  attr :post, :any, required: true
  attr :navigate, :any, required: true

  def post_row(assigns) do
    ~H"""
    <.link navigate={@navigate} class="row">
      <.icon name={row_icon(@post.kind)} class="size-5 shrink-0 text-ink-3" />
      <span class="flex-1 min-w-0">
        <span class="row-title block truncate">{row_title(@post)}</span>
        <span :if={row_meta(@post)} class="meta block truncate">{row_meta(@post)}</span>
      </span>
      <span class="meta shrink-0">{time_ago(@post.inserted_at)}</span>
    </.link>
    """
  end

  defp row_icon(:audio), do: "hero-musical-note"
  defp row_icon(:image_set), do: "hero-photo"
  defp row_icon(:tiding), do: "hero-megaphone"

  defp row_title(%{kind: :tiding, body: body}), do: truncate(body, 60)
  defp row_title(%{title: title}) when is_binary(title) and title != "", do: title
  defp row_title(%{kind: :audio}), do: "Untitled recording"
  defp row_title(%{kind: :image_set}), do: "Untitled post"

  defp row_meta(%{kind: :audio, duration_ms: ms}) when is_integer(ms),
    do: "Listen: #{format_duration(ms)}"

  defp row_meta(%{kind: :image_set, media: media}) when is_list(media) do
    count = length(media)
    "#{count} #{if count == 1, do: "Image", else: "Images"}"
  end

  defp row_meta(_), do: nil

  defp truncate(text, max) when byte_size(text) <= max, do: text
  defp truncate(text, max), do: String.slice(text, 0, max) <> "…"

  @doc """
  A feed entry: author and time, the post itself, then reactions. Multi-image
  posts advance on their own and audio plays while on screen (see the
  `.AutoplayCarousel` and `.AutoplayAudio` colocated hooks below).
  """
  attr :post, :any, required: true
  attr :navigate, :any, required: true
  attr :reactions, :map, required: true
  attr :comment_count, :integer, default: 0

  def feed_card(assigns) do
    ~H"""
    <article class="py-6 space-y-4">
      <.link navigate={@navigate} class="flex items-center gap-3 group">
        <.avatar
          avatar_url={@post.user.profile.avatar_url}
          display_name={@post.user.profile.display_name}
          size="size-10"
        />
        <span class="flex-1 min-w-0">
          <span class="row-title block truncate group-hover:text-red">
            {@post.user.profile.display_name}
          </span>
          <span class="meta">{kind_label(@post.kind)}, {time_ago(@post.inserted_at)}</span>
        </span>
      </.link>

      <.link
        :if={@post.kind == :tiding}
        navigate={@navigate}
        class="block font-serif text-xl leading-relaxed whitespace-pre-line line-clamp-6 break-words"
        phx-no-format
      >{@post.body}</.link>

      <div :if={@post.kind == :image_set} class="space-y-3">
        <div
          :if={length(@post.media) > 1}
          id={"carousel-#{@post.id}"}
          phx-hook=".AutoplayCarousel"
          phx-update="ignore"
          class="relative rounded-lg overflow-hidden bg-sunken select-none"
        >
          <.link navigate={@navigate} class="relative block aspect-square sm:aspect-video w-full">
            <img
              :for={{m, idx} <- Enum.with_index(@post.media)}
              src={m.url}
              class={[
                "carousel-slide absolute inset-0 w-full h-full object-cover transition-opacity duration-500",
                if(idx == 0, do: "opacity-100 z-10", else: "opacity-0")
              ]}
            />
          </.link>
          <button
            type="button"
            class="carousel-prev absolute inset-y-0 left-0 w-1/3 z-20 cursor-w-resize"
            aria-label="Previous image"
          />
          <button
            type="button"
            class="carousel-next absolute inset-y-0 right-0 w-1/3 z-20 cursor-e-resize"
            aria-label="Next image"
          />
          <span class="carousel-counter absolute top-2.5 right-2.5 z-20 text-xs font-semibold px-2 py-0.5 rounded bg-black/70 text-white pointer-events-none">
            1/{length(@post.media)}
          </span>
          <div class="absolute bottom-2.5 inset-x-0 z-20 flex items-center justify-center gap-1.5 pointer-events-none">
            <span
              :for={{_m, idx} <- Enum.with_index(@post.media)}
              class={[
                "carousel-dot size-1.5 rounded-full",
                if(idx == 0, do: "bg-white", else: "bg-white/40")
              ]}
            />
          </div>
        </div>

        <.link
          :if={length(@post.media) == 1}
          navigate={@navigate}
          class="block rounded-lg overflow-hidden bg-sunken"
        >
          <img src={hd(@post.media).url} class="aspect-video w-full object-cover" />
        </.link>

        <.link :if={@post.title not in [nil, ""]} navigate={@navigate} class="block">
          {@post.title}
        </.link>
      </div>

      <div
        :if={@post.kind == :audio}
        id={"audio-card-#{@post.id}"}
        phx-hook=".AutoplayAudio"
        phx-update="ignore"
        data-src={audio_url(@post)}
        data-duration-ms={@post.duration_ms}
        class="well flex items-center gap-3.5"
      >
        <button
          type="button"
          class="audio-toggle btn btn-primary btn-icon rounded-full shrink-0"
          aria-label="Play or pause"
        >
          <.icon name="hero-play-solid" class="audio-icon-play size-4" />
          <.icon name="hero-pause-solid" class="audio-icon-pause size-4 hidden" />
        </button>
        <.link navigate={@navigate} class="flex-1 min-w-0">
          <span class="row-title block truncate">
            {if @post.title not in [nil, ""], do: @post.title, else: "Untitled recording"}
          </span>
          <span class="flex items-center gap-3 mt-1.5">
            <span class="audio-progress relative h-1 rounded-full bg-rule-strong overflow-hidden flex-1">
              <span class="audio-fill absolute inset-y-0 left-0 bg-red" style="width: 0%" />
            </span>
            <span class="audio-time meta shrink-0 tabular-nums">
              {format_duration(@post.duration_ms)}
            </span>
          </span>
        </.link>
      </div>

      <div class="flex items-center gap-1 -ml-3">
        <button
          type="button"
          phx-click="toggle_reaction"
          phx-value-kind="heart"
          phx-value-post_id={@post.id}
          class="react"
          aria-pressed={to_string(@reactions.hearted?)}
          aria-label="Heart"
        >
          <.icon name={if @reactions.hearted?, do: "hero-heart-solid", else: "hero-heart"} />
          <span>{@reactions.heart_count}</span>
        </button>
        <button
          type="button"
          phx-click="toggle_reaction"
          phx-value-kind="torch"
          phx-value-post_id={@post.id}
          class="react"
          aria-pressed={to_string(@reactions.torched?)}
          aria-label="Torch"
        >
          <.icon name={if @reactions.torched?, do: "hero-fire-solid", else: "hero-fire"} />
          <span>{@reactions.torch_count}</span>
        </button>
        <.comment_button post_id={@post.id} count={@comment_count} />
      </div>
    </article>

    <script :type={Phoenix.LiveView.ColocatedHook} name=".AutoplayCarousel">
      export default {
        mounted() {
          this.index = 0;
          this.slides = Array.from(this.el.querySelectorAll(".carousel-slide"));
          this.dots = Array.from(this.el.querySelectorAll(".carousel-dot"));
          this.counter = this.el.querySelector(".carousel-counter");
          this.count = this.slides.length;
          this.timer = null;

          const show = (idx) => {
            this.index = ((idx % this.count) + this.count) % this.count;
            this.slides.forEach((slide, i) => {
              slide.classList.toggle("opacity-100", i === this.index);
              slide.classList.toggle("z-10", i === this.index);
              slide.classList.toggle("opacity-0", i !== this.index);
            });
            this.dots.forEach((dot, i) => {
              dot.classList.toggle("bg-white", i === this.index);
              dot.classList.toggle("bg-white/40", i !== this.index);
            });
            if (this.counter) this.counter.textContent = `${this.index + 1}/${this.count}`;
          };

          const next = () => show(this.index + 1);
          const prev = () => show(this.index - 1);

          const startAutoplay = () => {
            if (this.timer || this.count <= 1) return;
            this.timer = setInterval(next, 3000);
          };
          const stopAutoplay = () => {
            clearInterval(this.timer);
            this.timer = null;
          };
          this.stopAutoplay = stopAutoplay;

          this.el.querySelector(".carousel-prev")?.addEventListener("click", e => {
            e.preventDefault();
            e.stopPropagation();
            prev();
          });
          this.el.querySelector(".carousel-next")?.addEventListener("click", e => {
            e.preventDefault();
            e.stopPropagation();
            next();
          });

          this.observer = new IntersectionObserver(entries => {
            entries.forEach(entry => {
              if (entry.isIntersecting && entry.intersectionRatio >= 0.6) startAutoplay();
              else stopAutoplay();
            });
          }, { threshold: [0, 0.6, 1] });
          this.observer.observe(this.el);
        },
        destroyed() {
          this.observer?.disconnect();
          this.stopAutoplay?.();
        }
      };
    </script>

    <script :type={Phoenix.LiveView.ColocatedHook} name=".AutoplayAudio">
      export default {
        mounted() {
          const src = this.el.dataset.src;
          if (!src) return;

          this.audio = new Audio(src);
          this.userPaused = false;

          const totalMs = parseInt(this.el.dataset.durationMs || "0", 10);
          const playIcon = this.el.querySelector(".audio-icon-play");
          const pauseIcon = this.el.querySelector(".audio-icon-pause");
          const fill = this.el.querySelector(".audio-fill");
          const time = this.el.querySelector(".audio-time");
          const toggle = this.el.querySelector(".audio-toggle");

          const format = seconds => {
            const total = Math.max(0, Math.round(seconds));
            return `${Math.floor(total / 60)}:${String(total % 60).padStart(2, "0")}`;
          };

          const showPlaying = playing => {
            playIcon?.classList.toggle("hidden", playing);
            pauseIcon?.classList.toggle("hidden", !playing);
          };

          this.audio.addEventListener("play", () => {
            showPlaying(true);
            window.dispatchEvent(new CustomEvent("khenes:audio-play", { detail: { id: this.el.id } }));
          });
          this.audio.addEventListener("pause", () => showPlaying(false));
          this.audio.addEventListener("ended", () => {
            showPlaying(false);
            this.userPaused = true;
          });
          this.audio.addEventListener("timeupdate", () => {
            if (this.audio.duration && fill) {
              fill.style.width = `${(this.audio.currentTime / this.audio.duration) * 100}%`;
            }
            if (time) {
              time.textContent = totalMs
                ? `${format(this.audio.currentTime)} / ${format(totalMs / 1000)}`
                : format(this.audio.currentTime);
            }
          });

          this.onOtherPlay = e => {
            if (e.detail.id !== this.el.id) this.audio.pause();
          };
          window.addEventListener("khenes:audio-play", this.onOtherPlay);

          toggle?.addEventListener("click", e => {
            e.preventDefault();
            e.stopPropagation();
            if (this.audio.paused) {
              this.userPaused = false;
              this.audio.play().catch(() => {});
            } else {
              this.userPaused = true;
              this.audio.pause();
            }
          });

          this.observer = new IntersectionObserver(entries => {
            entries.forEach(entry => {
              if (entry.isIntersecting && entry.intersectionRatio >= 0.6) {
                if (!this.userPaused) this.audio.play().catch(() => {});
              } else {
                this.audio.pause();
              }
            });
          }, { threshold: [0, 0.6, 1] });
          this.observer.observe(this.el);
        },
        destroyed() {
          this.observer?.disconnect();
          if (this.onOtherPlay) window.removeEventListener("khenes:audio-play", this.onOtherPlay);
          this.audio?.pause();
        }
      };
    </script>
    """
  end

  defp kind_label(:audio), do: "Audio"
  defp kind_label(:image_set), do: "Photos"
  defp kind_label(:tiding), do: "Tiding"
  defp kind_label(_), do: "Post"

  defp audio_url(%{media: media}) do
    Enum.find_value(media, fn m -> m.kind == :audio && m.url end)
  end

  @doc "A round shortcut to one post, for the strip on a profile."
  attr :post, :any, required: true
  attr :navigate, :any, required: true

  def post_circle(assigns) do
    ~H"""
    <.link
      navigate={@navigate}
      title={row_title(@post)}
      aria-label={row_title(@post)}
      class="flex items-center justify-center size-12 rounded-full border border-rule-strong bg-surface text-ink-2 shrink-0 hover:border-red hover:text-red"
    >
      <.icon name={row_icon(@post.kind)} class="size-5" />
    </.link>
    """
  end

  @doc "The leading '+' circle in that same strip: starts a new post."
  attr :rest, :global

  def new_post_circle(assigns) do
    ~H"""
    <button
      type="button"
      aria-label="New tiding"
      class="flex items-center justify-center size-12 rounded-full bg-red text-on-red shrink-0 cursor-pointer"
      {@rest}
    >
      <.icon name="hero-plus" class="size-5" />
    </button>
    """
  end

  @doc """
  The comment button + count on a feed card / post detail. Fires
  `open_comments` on the server and shows the shared `#comment-modal` on the
  client in the same click, so the modal opens without a round-trip.
  """
  attr :post_id, :any, required: true
  attr :count, :integer, required: true

  def comment_button(assigns) do
    ~H"""
    <button
      type="button"
      id={"comment-button-#{@post_id}"}
      phx-click={JS.push("open_comments", value: %{post_id: @post_id}) |> show_modal("comment-modal")}
      class="react"
      aria-label="Comments"
    >
      <.icon name="hero-chat-bubble-left" />
      <span>{@count}</span>
    </button>
    """
  end

  @doc """
  The single shared comment modal, driven by whichever post the viewer most
  recently opened. `#comment-modal` is a stable DOM id so the show/hide JS
  commands can always find it.
  """
  attr :post_id, :any, default: nil
  attr :comments, :list, default: []
  attr :current_scope, :any, default: nil

  def comment_modal(assigns) do
    ~H"""
    <.modal id="comment-modal" on_cancel={JS.push("close_comments")}>
      <div class="flex flex-col max-h-[75vh] sm:max-h-[70vh]">
        <h3 class="heading pb-3 pr-8">Comments</h3>

        <div id="comment-list" class="flex-1 overflow-y-auto">
          <div :if={@comments != []} class="rows">
            <div :for={comment <- @comments} class="flex items-start gap-3 py-3">
              <.avatar
                avatar_url={comment.user.profile.avatar_url}
                display_name={comment.user.profile.display_name}
                size="size-8"
              />
              <div class="flex-1 min-w-0">
                <p class="flex items-baseline gap-2">
                  <span class="text-sm font-semibold truncate">
                    {comment.user.profile.display_name}
                  </span>
                  <span class="meta shrink-0">{time_ago(comment.inserted_at)}</span>
                </p>
                <p class="text-sm leading-relaxed whitespace-pre-line break-words">{comment.body}</p>
              </div>
            </div>
          </div>

          <p :if={@comments == []} class="meta border-t border-rule py-8">
            No comments yet. Be the first to say something.
          </p>
        </div>

        <form
          :if={@current_scope}
          id="comment-form"
          phx-submit="add_comment"
          phx-hook=".CommentForm"
          class="flex items-center gap-2 pt-4"
        >
          <input type="hidden" name="post_id" value={@post_id} />
          <input
            type="text"
            name="body"
            placeholder="Write a comment"
            aria-label="Write a comment"
            autocomplete="off"
            maxlength="2000"
            required
            class="field flex-1 min-w-0"
          />
          <button type="submit" class="btn btn-primary">Post</button>
        </form>

        <.link :if={!@current_scope} navigate={~p"/users/log-in"} class="link pt-4 text-sm">
          Log in to join the conversation
        </.link>
      </div>

      <script :type={Phoenix.LiveView.ColocatedHook} name=".CommentForm">
        export default {
          mounted() {
            this.handleEvent("reset-comment-form", () => this.el.reset());
          }
        };
      </script>
    </.modal>
    """
  end
end
