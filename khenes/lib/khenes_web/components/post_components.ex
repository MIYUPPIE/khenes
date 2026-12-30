defmodule KhenesWeb.PostComponents do
  @moduledoc """
  A post as it looks in a list, and the parts it shares with its own page: the
  words, the photos, the recording.

  Nothing here answers a press. Hearts, torches and comments belong to
  `KhenesWeb.PostLive.Actions`; playing, swiping and menus are done in
  `assets/js`, which finds what it needs by data attributes.
  """
  use Phoenix.Component

  use Phoenix.VerifiedRoutes,
    endpoint: KhenesWeb.Endpoint,
    router: KhenesWeb.Router,
    statics: KhenesWeb.static_paths()

  import KhenesWeb.CoreComponents, only: [icon: 1]

  import KhenesWeb.KhenesComponents,
    only: [avatar: 1, format_duration: 1, plural: 2, plural: 3, time: 1]

  import KhenesWeb.PlanComponents, only: [announcement: 1]
  import KhenesWeb.PlayerComponents

  alias Phoenix.LiveView.JS

  # Longer than this and a card shows the start, with a way to the rest.
  @long 480

  @doc """
  One post in a list. `engagement` is one entry of
  `Khenes.Posts.engagement_for/2`; `viewer` is whoever is looking, or `nil`.
  """
  attr :id, :string, required: true
  attr :post, :any, required: true
  attr :engagement, :map, required: true
  attr :viewer, :any, default: nil

  def post_card(assigns) do
    assigns = assign(assigns, :mine?, assigns.viewer != nil and mine?(assigns))

    ~H"""
    <article
      id={@id}
      data-card
      tabindex="-1"
      aria-label={"#{@post.user.profile.display_name}: #{headline(@post)}"}
      class="py-6 border-b border-rule scroll-mt-20 focus:outline-none"
    >
      <div class="flex items-center gap-3">
        <.byline post={@post} class="flex-1" />
        <details :if={@mine?} id={"menu-#{@post.id}"} data-menu>
          <summary class="btn btn-quiet btn-icon -mr-2" aria-label="More about this post">
            <.icon name="hero-ellipsis-horizontal" class="size-5" />
          </summary>
          <div class="menu">
            <.link navigate={~p"/posts/#{@post.id}"} class="menu-item" data-menu-close>
              <.icon name="hero-arrow-top-right-on-square" class="size-4.5 text-ink-3" /> Open
            </.link>
            <button
              type="button"
              id={"delete-#{@post.id}"}
              class="menu-item"
              data-menu-close
              data-dialog-open="delete-post"
              phx-click={JS.push("ask_delete", value: %{id: @post.id})}
            >
              <.icon name="hero-trash" class="size-4.5 text-ink-3" /> Delete
            </button>
          </div>
        </details>
      </div>

      <div class="mt-4">
        <%= case @post.kind do %>
          <% :tiding -> %>
            <.words
              text={@post.body}
              class={[
                "font-serif",
                if(short?(@post.body), do: "text-2xl leading-snug", else: "text-xl leading-relaxed"),
                long?(@post.body) && "line-clamp-8"
              ]}
            />
            <.link
              :if={long?(@post.body)}
              navigate={~p"/posts/#{@post.id}"}
              class="link mt-2 inline-block text-sm"
            >
              Read on
            </.link>
          <% :image_set -> %>
            <.photos post={@post} />
            <.words :if={@post.title not in [nil, ""]} text={@post.title} class="mt-3" />
          <% :audio -> %>
            <.recording post={@post} listeners={@engagement.listener_count} />
          <% :gathering -> %>
            <.announcement
              :if={@post.gathering}
              id={"about-#{@post.id}"}
              gathering={@post.gathering}
              host={@post.user}
              going={@engagement.going}
              viewer={@viewer}
            />
        <% end %>
      </div>

      <.live_component
        module={KhenesWeb.PostLive.Actions}
        id={"actions-#{@post.id}"}
        post={@post}
        engagement={@engagement}
        viewer={@viewer}
        class="mt-3"
      />
    </article>
    """
  end

  defp mine?(%{viewer: viewer, post: post}), do: viewer.id == post.user_id

  @doc "Who posted it and when. The time is the way to the post's own page."
  attr :post, :any, required: true
  attr :class, :any, default: nil

  def byline(assigns) do
    ~H"""
    <div class={["flex items-center gap-3 min-w-0", @class]}>
      <.link navigate={~p"/profile/#{@post.user_id}"} tabindex="-1" aria-hidden="true">
        <.avatar
          avatar_url={@post.user.profile.avatar_url}
          display_name={@post.user.profile.display_name}
          size="size-10"
        />
      </.link>
      <p class="min-w-0 leading-tight">
        <.link
          navigate={~p"/profile/#{@post.user_id}"}
          class="row-title block truncate hover:text-red"
        >
          {@post.user.profile.display_name}
        </.link>
        <.link navigate={~p"/posts/#{@post.id}"} class="meta hover:text-ink">
          {kind_label(@post)}<.time at={@post.inserted_at} />
        </.link>
      </p>
    </div>
    """
  end

  defp kind_label(%{kind: :audio, gathering_id: id}) when id != nil, do: "Recorded live, "
  defp kind_label(%{kind: :audio}), do: "Recording, "
  defp kind_label(%{kind: :gathering}), do: "Planned a Gathering, "
  defp kind_label(_post), do: ""

  @doc "What people wrote, with its line breaks, and links that can be followed."
  attr :text, :string, required: true
  attr :class, :any, default: nil

  def words(assigns) do
    ~H"""
    <p class={["whitespace-pre-line break-words", @class]} phx-no-format>{linked(@text)}</p>
    """
  end

  # A full stop or bracket after an address belongs to the sentence.
  @address ~r{https?://[^\s<>"]*[^\s<>".,;:!?'\)\]]}

  defp linked(text) do
    @address
    |> Regex.split(text, include_captures: true)
    |> Enum.with_index()
    |> Enum.map(fn
      {url, at} when rem(at, 2) == 1 ->
        {:safe, url} = Phoenix.HTML.html_escape(url)

        ~s(<a href="#{url}" target="_blank" rel="noopener nofollow ugc" class="link">#{url}</a>)

      {words, _at} ->
        {:safe, words} = Phoenix.HTML.html_escape(words)
        words
    end)
    |> Phoenix.HTML.raw()
  end

  @doc """
  One photo, or several to swipe through. Double-tapping hearts the post. The
  frame has its height before the pictures arrive, so nothing jumps.
  """
  attr :post, :any, required: true

  def photos(assigns) do
    assigns = assign(assigns, :count, length(assigns.post.media))

    ~H"""
    <div
      data-carousel={@count > 1}
      class="relative rounded-lg overflow-hidden bg-sunken select-none"
      role={@count > 1 && "group"}
      aria-label={@count > 1 && "#{@count} photos"}
    >
      <div data-slides data-double-tap={"#heart-#{@post.id}"} class="aspect-[4/3]">
        <img
          :for={{photo, n} <- Enum.with_index(@post.media, 1)}
          src={photo.url}
          alt={alt(@post, n, @count)}
          loading="lazy"
          draggable="false"
          class="photo size-full object-cover"
        />
      </div>

      <%= if @count > 1 do %>
        <span
          data-counter
          class="absolute top-3 right-3 px-2 py-0.5 rounded bg-black/70 text-white text-xs font-semibold tabular-nums"
        >1/{@count}</span>
        <button
          :for={{by, side, icon, name} <- turns()}
          type="button"
          data-turn={by}
          aria-label={name}
          class={[
            "absolute top-1/2 -mt-4.5 size-9 rounded-full bg-black/70 text-white cursor-pointer hidden sm:flex items-center justify-center",
            side
          ]}
        >
          <.icon name={icon} class="size-5" />
        </button>
        <div class="absolute bottom-3 inset-x-0 flex justify-center gap-1.5" aria-hidden="true">
          <span :for={n <- 1..@count} data-dot data-on={n == 1}></span>
        </div>
      <% end %>
    </div>
    """
  end

  defp turns do
    [
      {-1, "left-3", "hero-chevron-left", "Previous photo"},
      {1, "right-3", "hero-chevron-right", "Next photo"}
    ]
  end

  @doc "Says what a photo is to someone who cannot see it, as far as we know."
  def alt(post, n, count) do
    which = if count > 1, do: "Photo #{n} of #{count}", else: "Photo"
    if post.title in [nil, ""], do: which, else: "#{which}: #{post.title}"
  end

  attr :post, :any, required: true
  attr :listeners, :integer, required: true

  defp recording(assigns) do
    ~H"""
    <.playable
      of={@post}
      id={"track-#{@post.id}"}
      data-autoplay
      class="panel flex items-center gap-4"
    >
      <.play_button title={title(@post)} />
      <div class="flex-1 min-w-0">
        <.link navigate={~p"/posts/#{@post.id}"} class="row-title block truncate hover:text-red">
          {title(@post)}
        </.link>
        <.scrubber post={@post} id={"wave-#{@post.id}"} class="mt-1.5 h-9" />
        <p class="meta mt-1.5 flex justify-between gap-4 tabular-nums">
          <span data-time data-idle={heard_by(@listeners)}>{heard_by(@listeners)}</span>
          <span>{format_duration(@post.duration_ms)}</span>
        </p>
      </div>
    </.playable>
    """
  end

  @doc "The shape of a recording to move along, or a plain line when it has none."
  attr :post, :any, required: true
  attr :id, :string, required: true
  attr :class, :any, default: "h-9"

  def scrubber(assigns) do
    ~H"""
    <.waveform
      :if={@post.waveform}
      id={@id}
      bars={@post.waveform}
      duration_ms={@post.duration_ms}
      class={@class}
    />
    <.progress_line :if={!@post.waveform} duration_ms={@post.duration_ms} />
    """
  end

  @doc "How many people listened, or nothing at all while nobody has."
  def heard_by(0), do: ""
  def heard_by(n), do: "#{n} #{plural(n, "person", "people")} listened"

  @doc "A recording on one line, to pick what to hear."
  attr :post, :any, required: true
  attr :id, :string, required: true
  attr :by?, :boolean, default: true, doc: "say whose it is"
  attr :at_ms, :integer, default: 0, doc: "where they stopped last time"
  slot :inner_block, doc: "what else can be done with it"

  def recording_row(assigns) do
    ~H"""
    <.playable
      of={@post}
      id={@id}
      class="row"
      {started(@post, @at_ms)}
    >
      <.play_button title={title(@post)} size={:sm} />
      <div class="flex-1 min-w-0">
        <.link navigate={~p"/posts/#{@post.id}"} class="row-title block truncate hover:text-red">
          {title(@post)}
        </.link>
        <p class="meta flex gap-3 tabular-nums">
          <span :if={@by?} class="truncate">{@post.user.profile.display_name}</span>
          <span data-time data-idle={length_left(@post, @at_ms)} class="shrink-0">{length_left(
            @post,
            @at_ms
          )}</span>
        </p>
        <div :if={@at_ms > 0} class="mt-2 h-0.5 bg-rule-strong" aria-hidden="true">
          <div class="h-full bg-red origin-left" style="transform: scaleX(var(--at, 0))"></div>
        </div>
      </div>
      {render_slot(@inner_block)}
    </.playable>
    """
  end

  # Shown until it is played, and again once something else is (player/page.js).
  defp started(%{duration_ms: ms}, at) when at > 0 and is_integer(ms) and ms > 0 do
    from = Float.round(min(at / ms, 1.0), 4)
    ["data-from": from, style: "--at: #{from}"]
  end

  defp started(_post, _at), do: []

  defp length_left(%{duration_ms: ms}, at) when at > 0 and is_integer(ms),
    do: "#{format_duration(max(ms - at, 0))} left"

  defp length_left(%{duration_ms: ms}, _at), do: format_duration(ms)

  @doc "A post in a few words, for a page title or a shared link."
  def headline(%{kind: :audio} = post), do: title(post)
  def headline(%{kind: :gathering, gathering: %{title: title}}), do: shorten(title)
  def headline(%{title: title}) when title not in [nil, ""], do: shorten(title)
  def headline(%{kind: :tiding, body: body}), do: shorten(body)

  def headline(%{kind: :image_set, media: media}) do
    count = length(media)
    if count == 1, do: "A photo", else: "#{count} #{plural(count, "photo")}"
  end

  defp shorten(text) do
    text = text |> String.split() |> Enum.join(" ")
    if String.length(text) > 70, do: String.trim(String.slice(text, 0, 68)) <> "…", else: text
  end

  defp short?(body), do: String.length(body) <= 140 and length(String.split(body, "\n")) <= 3
  defp long?(body), do: String.length(body) > @long or length(String.split(body, "\n")) > 8
end
