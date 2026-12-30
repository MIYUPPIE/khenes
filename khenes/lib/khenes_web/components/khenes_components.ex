defmodule KhenesWeb.KhenesComponents do
  @moduledoc """
  Khenes-specific UI components: page headings, avatars, post rows and cards,
  comments, and the live-room panels. Framework-generic building blocks live
  in `CoreComponents`; the CSS classes used here are in `assets/css/app.css`.
  """
  use Phoenix.Component

  use Phoenix.VerifiedRoutes,
    endpoint: KhenesWeb.Endpoint,
    router: KhenesWeb.Router,
    statics: KhenesWeb.static_paths()

  alias Phoenix.LiveView.JS

  import KhenesWeb.CoreComponents, only: [icon: 1, modal: 1, show_modal: 2]

  @doc "The heading block at the top of a page, with optional actions on the right."
  attr :title, :string, required: true
  attr :subtitle, :string, default: nil
  slot :actions

  def page_header(assigns) do
    ~H"""
    <div class="flex flex-wrap items-end justify-between gap-4 pb-6">
      <div class="min-w-0">
        <h1 class="title">{@title}</h1>
        <p :if={@subtitle} class="mt-2 text-ink-2">{@subtitle}</p>
      </div>
      <div :if={@actions != []} class="flex gap-2">{render_slot(@actions)}</div>
    </div>
    """
  end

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

  @doc "What a list shows when it has nothing in it."
  attr :title, :string, required: true
  slot :inner_block
  slot :actions

  def empty_state(assigns) do
    ~H"""
    <div class="empty border-t border-rule">
      <h2 class="heading">{@title}</h2>
      <p :if={@inner_block != []}>{render_slot(@inner_block)}</p>
      <div :if={@actions != []} class="mt-5 flex flex-wrap gap-2">{render_slot(@actions)}</div>
    </div>
    """
  end

  attr :count, :integer, required: true
  attr :label, :string, required: true
  attr :navigate, :any, default: nil

  def stat(assigns) do
    ~H"""
    <.link :if={@navigate} navigate={@navigate} class="block py-3 group">
      <span class="block font-serif text-2xl leading-none group-hover:text-red">{@count}</span>
      <span class="meta">{@label}</span>
    </.link>
    <div :if={!@navigate} class="py-3">
      <span class="block font-serif text-2xl leading-none">{@count}</span>
      <span class="meta">{@label}</span>
    </div>
    """
  end

  attr :avatar_url, :string, default: nil
  attr :display_name, :string, required: true
  attr :size, :string, default: "size-16"

  def avatar(assigns) do
    ~H"""
    <div class={[@size, "rounded-full overflow-hidden shrink-0 bg-sunken"]}>
      <img :if={@avatar_url} src={@avatar_url} alt={@display_name} class="w-full h-full object-cover" />
      <div
        :if={!@avatar_url}
        class="w-full h-full flex items-center justify-center font-serif text-lg text-ink-2"
      >
        {initial(@display_name)}
      </div>
    </div>
    """
  end

  defp initial(name) when is_binary(name) do
    name |> String.trim() |> String.first() |> Kernel.||("?") |> String.upcase()
  end

  defp initial(_), do: "?"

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

  @doc "Formats milliseconds as M:SS for audio post durations."
  def format_duration(ms) when is_integer(ms) do
    total_seconds = div(ms, 1000)
    minutes = div(total_seconds, 60)
    seconds = rem(total_seconds, 60)
    "#{minutes}:#{String.pad_leading(Integer.to_string(seconds), 2, "0")}"
  end

  def format_duration(_), do: "0:00"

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

  @doc """
  Short relative time for a feed card's timestamp.
  """
  def time_ago(datetime) do
    diff = DateTime.diff(DateTime.utc_now(), datetime, :second)

    cond do
      diff < 60 -> "now"
      diff < 3600 -> "#{div(diff, 60)}m"
      diff < 86_400 -> "#{div(diff, 3600)}h"
      diff < 604_800 -> "#{div(diff, 86_400)}d"
      diff < 2_419_200 -> "#{div(diff, 604_800)}w"
      true -> Calendar.strftime(datetime, "%b %-d")
    end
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

  @doc """
  The broadcaster's live audio effects control panel — gain, noise gate,
  4-band EQ, compressor, reverb, and limiter, all adjustable while a
  Gathering is live. A single form with `phx-change="update_effect"`;
  every control's `name` is a bracketed path (`compressor[ratio]`,
  `noise_gate[enabled]`, ...) so Phoenix's own form-param parsing
  reassembles the exact nested shape `Khenes.Media.Audio.Params` expects,
  and `Khenes.Media.Audio.Params.merge/2` (already exercised against
  string-keyed, partial, and even hostile input in
  `params_test.exs`) does the rest — no bespoke parsing needed here.
  """
  attr :params, :map, required: true

  def effects_panel(assigns) do
    ~H"""
    <section class="panel space-y-5">
      <div>
        <h3 class="heading">Sound</h3>
        <p class="meta">Gain, EQ, compression, reverb and limiting, adjustable while you're live.</p>
      </div>

      <form id="effects-form" phx-change="update_effect" class="space-y-4">
        <.range_row
          label="Input Gain"
          name="input_gain_db"
          value={@params.input_gain_db}
          min={-24.0}
          max={24.0}
          step={0.5}
          unit=" dB"
        />

        <.effect_section
          title="Noise Gate"
          enabled_name="noise_gate[enabled]"
          enabled={@params.noise_gate.enabled}
        >
          <.range_row
            label="Threshold"
            name="noise_gate[threshold_db]"
            value={@params.noise_gate.threshold_db}
            min={-80.0}
            max={0.0}
            step={1.0}
            unit=" dB"
          />
          <.range_row
            label="Attack"
            name="noise_gate[attack_ms]"
            value={@params.noise_gate.attack_ms}
            min={0.0}
            max={200.0}
            step={0.5}
            unit=" ms"
          />
          <.range_row
            label="Release"
            name="noise_gate[release_ms]"
            value={@params.noise_gate.release_ms}
            min={5.0}
            max={2000.0}
            step={5.0}
            unit=" ms"
          />
          <.range_row
            label="Hold"
            name="noise_gate[hold_ms]"
            value={@params.noise_gate.hold_ms}
            min={0.0}
            max={1000.0}
            step={5.0}
            unit=" ms"
          />
          <.range_row
            label="Floor"
            name="noise_gate[range_db]"
            value={@params.noise_gate.range_db}
            min={-90.0}
            max={0.0}
            step={1.0}
            unit=" dB"
          />
        </.effect_section>

        <div class="space-y-4 border-t border-rule pt-4">
          <h4 class="font-semibold text-sm">Equalizer</h4>

          <.eq_band
            title="High-pass (rumble cut)"
            enabled_name="eq[highpass][enabled]"
            enabled={@params.eq.highpass.enabled}
          >
            <.range_row
              label="Frequency"
              name="eq[highpass][freq]"
              value={@params.eq.highpass.freq}
              min={20.0}
              max={500.0}
              step={5.0}
              unit=" Hz"
            />
            <.range_row
              label="Q"
              name="eq[highpass][q]"
              value={@params.eq.highpass.q}
              min={0.3}
              max={5.0}
              step={0.05}
              unit=""
            />
          </.eq_band>

          <.eq_band
            title="Low Shelf"
            enabled_name="eq[low_shelf][enabled]"
            enabled={@params.eq.low_shelf.enabled}
          >
            <.range_row
              label="Frequency"
              name="eq[low_shelf][freq]"
              value={@params.eq.low_shelf.freq}
              min={20.0}
              max={1000.0}
              step={10.0}
              unit=" Hz"
            />
            <.range_row
              label="Gain"
              name="eq[low_shelf][gain_db]"
              value={@params.eq.low_shelf.gain_db}
              min={-15.0}
              max={15.0}
              step={0.5}
              unit=" dB"
            />
          </.eq_band>

          <.eq_band
            title="Mid Peak"
            enabled_name="eq[mid_peak][enabled]"
            enabled={@params.eq.mid_peak.enabled}
          >
            <.range_row
              label="Frequency"
              name="eq[mid_peak][freq]"
              value={@params.eq.mid_peak.freq}
              min={150.0}
              max={8000.0}
              step={10.0}
              unit=" Hz"
            />
            <.range_row
              label="Gain"
              name="eq[mid_peak][gain_db]"
              value={@params.eq.mid_peak.gain_db}
              min={-15.0}
              max={15.0}
              step={0.5}
              unit=" dB"
            />
            <.range_row
              label="Q"
              name="eq[mid_peak][q]"
              value={@params.eq.mid_peak.q}
              min={0.3}
              max={8.0}
              step={0.1}
              unit=""
            />
          </.eq_band>

          <.eq_band
            title="High Shelf (presence/air)"
            enabled_name="eq[high_shelf][enabled]"
            enabled={@params.eq.high_shelf.enabled}
            last?={true}
          >
            <.range_row
              label="Frequency"
              name="eq[high_shelf][freq]"
              value={@params.eq.high_shelf.freq}
              min={1500.0}
              max={18_000.0}
              step={100.0}
              unit=" Hz"
            />
            <.range_row
              label="Gain"
              name="eq[high_shelf][gain_db]"
              value={@params.eq.high_shelf.gain_db}
              min={-15.0}
              max={15.0}
              step={0.5}
              unit=" dB"
            />
          </.eq_band>
        </div>

        <.effect_section
          title="Compressor"
          enabled_name="compressor[enabled]"
          enabled={@params.compressor.enabled}
        >
          <.range_row
            label="Threshold"
            name="compressor[threshold_db]"
            value={@params.compressor.threshold_db}
            min={-60.0}
            max={0.0}
            step={1.0}
            unit=" dB"
          />
          <.range_row
            label="Ratio"
            name="compressor[ratio]"
            value={@params.compressor.ratio}
            min={1.0}
            max={20.0}
            step={0.5}
            unit=":1"
          />
          <.range_row
            label="Attack"
            name="compressor[attack_ms]"
            value={@params.compressor.attack_ms}
            min={0.0}
            max={200.0}
            step={0.5}
            unit=" ms"
          />
          <.range_row
            label="Release"
            name="compressor[release_ms]"
            value={@params.compressor.release_ms}
            min={5.0}
            max={2000.0}
            step={5.0}
            unit=" ms"
          />
          <.range_row
            label="Knee"
            name="compressor[knee_db]"
            value={@params.compressor.knee_db}
            min={0.0}
            max={24.0}
            step={0.5}
            unit=" dB"
          />
          <.range_row
            label="Makeup Gain"
            name="compressor[makeup_gain_db]"
            value={@params.compressor.makeup_gain_db}
            min={0.0}
            max={24.0}
            step={0.5}
            unit=" dB"
          />
        </.effect_section>

        <.effect_section
          title="Reverb"
          enabled_name="reverb[enabled]"
          enabled={@params.reverb.enabled}
        >
          <.range_row
            label="Mix"
            name="reverb[mix]"
            value={@params.reverb.mix}
            min={0.0}
            max={0.6}
            step={0.01}
            unit=""
          />
          <.range_row
            label="Room Size"
            name="reverb[room_size]"
            value={@params.reverb.room_size}
            min={0.0}
            max={1.0}
            step={0.01}
            unit=""
          />
          <.range_row
            label="Damping"
            name="reverb[damping]"
            value={@params.reverb.damping}
            min={0.0}
            max={1.0}
            step={0.01}
            unit=""
          />
        </.effect_section>

        <.effect_section
          title="Limiter"
          enabled_name="limiter[enabled]"
          enabled={@params.limiter.enabled}
        >
          <.range_row
            label="Ceiling"
            name="limiter[ceiling_db]"
            value={@params.limiter.ceiling_db}
            min={-12.0}
            max={0.0}
            step={0.5}
            unit=" dB"
          />
          <.range_row
            label="Attack"
            name="limiter[attack_ms]"
            value={@params.limiter.attack_ms}
            min={0.0}
            max={50.0}
            step={0.5}
            unit=" ms"
          />
          <.range_row
            label="Release"
            name="limiter[release_ms]"
            value={@params.limiter.release_ms}
            min={5.0}
            max={1000.0}
            step={5.0}
            unit=" ms"
          />
        </.effect_section>
      </form>
    </section>
    """
  end

  attr :label, :string, required: true
  attr :name, :string, required: true
  attr :value, :float, required: true
  attr :min, :float, required: true
  attr :max, :float, required: true
  attr :step, :float, default: 0.1
  attr :unit, :string, default: ""

  defp range_row(assigns) do
    ~H"""
    <label class="block">
      <span class="flex items-center justify-between text-sm">
        <span class="text-ink-2">{@label}</span>
        <span class="tabular-nums">{format_range_value(@value)}{@unit}</span>
      </span>
      <input
        type="range"
        name={@name}
        value={@value}
        min={@min}
        max={@max}
        step={@step}
        phx-debounce="150"
        class="slider"
      />
    </label>
    """
  end

  defp format_range_value(value) when is_float(value) do
    :erlang.float_to_binary(value, decimals: 2)
  end

  defp format_range_value(value), do: to_string(value)

  attr :title, :string, required: true
  attr :enabled_name, :string, default: nil
  attr :enabled, :boolean, default: true
  slot :inner_block, required: true

  defp effect_section(assigns) do
    ~H"""
    <div class="space-y-3 border-t border-rule pt-4">
      <div class="flex items-center justify-between">
        <h4 class="font-semibold text-sm">{@title}</h4>
        <.enabled_toggle
          :if={@enabled_name}
          name={@enabled_name}
          enabled={@enabled}
          label={@title}
        />
      </div>
      <div class={["space-y-3", !@enabled && "opacity-40 pointer-events-none"]}>
        {render_slot(@inner_block)}
      </div>
    </div>
    """
  end

  attr :title, :string, required: true
  attr :enabled_name, :string, required: true
  attr :enabled, :boolean, required: true
  attr :last?, :boolean, default: false
  slot :inner_block, required: true

  defp eq_band(assigns) do
    ~H"""
    <div class={["space-y-3", !@last? && "pb-3 border-b border-rule"]}>
      <div class="flex items-center justify-between">
        <span class="meta">{@title}</span>
        <.enabled_toggle name={@enabled_name} enabled={@enabled} label={@title} />
      </div>
      <div class={["space-y-3", !@enabled && "opacity-40 pointer-events-none"]}>
        {render_slot(@inner_block)}
      </div>
    </div>
    """
  end

  attr :name, :string, required: true
  attr :enabled, :boolean, required: true
  attr :label, :string, required: true

  defp enabled_toggle(assigns) do
    ~H"""
    <label class="inline-flex items-center">
      <input type="hidden" name={@name} value="false" />
      <input
        type="checkbox"
        name={@name}
        value="true"
        checked={@enabled}
        class="switch"
        aria-label={"Enable #{@label}"}
      />
    </label>
    """
  end

  @doc """
  Ephemeral, PubSub-only Gathering chat — shared by `KhenesWeb.GatheringLive.Show`
  (listener view) and `KhenesWeb.GatheringLive.New` (the broadcaster's own
  Studio page, which stays mounted for the whole broadcast, so the host
  needs to be able to see and answer the room too). Both LiveViews own
  their own `chat_messages`/`chat_draft` assigns and `"send_chat"` /
  `{:chat_message, message}` handling — this component is just the
  rendering, kept in one place so the two pages' chat UIs can't drift.
  """
  attr :messages, :list, required: true
  attr :draft, :string, required: true

  def chat_panel(assigns) do
    ~H"""
    <section class="panel space-y-3">
      <div>
        <h3 class="heading">Room chat</h3>
        <p class="meta">Messages are not saved.</p>
      </div>

      <div id="chat-messages" class="well h-60 overflow-y-auto flex flex-col-reverse gap-2">
        <div :for={message <- @messages} class="text-sm leading-relaxed break-words">
          <span class="font-semibold mr-1.5">{message.display_name}</span>{message.body}
        </div>
        <p :if={@messages == []} class="meta m-auto">Nothing said yet.</p>
      </div>

      <form phx-submit="send_chat" class="flex items-center gap-2">
        <input
          type="text"
          name="body"
          value={@draft}
          placeholder="Say something to the room"
          aria-label="Say something to the room"
          autocomplete="off"
          class="field flex-1 min-w-0"
        />
        <button type="submit" class="btn">Send</button>
      </form>
    </section>
    """
  end

  @doc """
  Live captions / transcript — shared by `KhenesWeb.GatheringLive.Show`
  (listener view) and `KhenesWeb.GatheringLive.New` (broadcaster's Studio,
  which additionally gets `show_toggle` to turn captioning on/off via
  `Khenes.Media.Transcription.set_enabled/2`). `segments` is expected
  newest-first (same convention as `chat_panel`'s `messages` — see that
  doc — and for the same reason: `flex-col-reverse` below auto-anchors
  scroll to the newest caption with no JS).

  Once `Khenes.Workers.ArchiveGathering` replaces the provisional live
  captions with an accurate final pass (see
  `Khenes.Transcripts.replace_final!/2`), `finalized` flips this panel's
  badge and enables the transcript download link — before that, a
  Gathering that's still live has no complete transcript to download
  yet, only whatever captions have streamed in so far.
  """
  attr :segments, :list, required: true
  attr :gathering_id, :string, required: true
  attr :finalized, :boolean, default: false
  attr :show_toggle, :boolean, default: false
  attr :enabled, :boolean, default: true

  def transcript_panel(assigns) do
    ~H"""
    <section class="panel space-y-3">
      <div class="flex items-center justify-between gap-3">
        <div>
          <h3 class="heading">Captions</h3>
          <p :if={@finalized} class="text-sm font-semibold text-ok">Final Transcript</p>
          <p :if={!@finalized and @segments != []} class="meta">Live and provisional</p>
        </div>
        <label :if={@show_toggle} class="inline-flex items-center gap-2 cursor-pointer">
          <span class="meta">Live captions</span>
          <input type="checkbox" checked={@enabled} phx-click="toggle_captions" class="switch" />
        </label>
      </div>

      <div id="transcript-segments" class="well h-48 overflow-y-auto flex flex-col-reverse gap-2">
        <div :for={segment <- @segments} class="text-sm leading-relaxed">
          <span class="meta tabular-nums mr-2">{format_duration(segment.start_ms)}</span>{segment.text}
        </div>
        <p :if={@segments == []} class="meta m-auto text-center">
          Captions will appear here once someone starts talking.
        </p>
      </div>

      <.link
        :if={@segments != []}
        href={~p"/gatherings/#{@gathering_id}/transcript.srt"}
        class="link inline-flex items-center gap-1.5 text-sm"
      >
        <.icon name="hero-arrow-down-tray" />
        Download {if @finalized, do: "transcript", else: "captions so far"} (.srt)
      </.link>
    </section>
    """
  end
end
