defmodule KhenesWeb.PlayerComponents do
  @moduledoc """
  The controls for playing something, wherever it is shown. They carry no
  behaviour: `assets/js/player/page.js` finds them by their data attributes and
  keeps every copy of a recording in step with the one player.
  """
  use Phoenix.Component

  use Phoenix.VerifiedRoutes,
    endpoint: KhenesWeb.Endpoint,
    router: KhenesWeb.Router,
    statics: KhenesWeb.static_paths()

  import KhenesWeb.CoreComponents, only: [icon: 1]

  @doc "What the player needs to know about a recording, or about a live room."
  def track(%Khenes.Posts.Post{kind: :audio} = post) do
    %{
      id: post.id,
      kind: "post",
      src: Enum.find_value(post.media, &(&1.kind == :audio && &1.url)),
      title: title(post),
      by: post.user.profile.display_name,
      art: post.user.profile.avatar_url,
      href: ~p"/posts/#{post.id}",
      duration: (post.duration_ms || 0) / 1000
    }
  end

  def track(%Khenes.Gatherings.Gathering{} = gathering) do
    %{
      id: "room:#{gathering.id}",
      kind: "room",
      src: Khenes.Gatherings.manifest_url(gathering),
      title: gathering.title,
      by: gathering.user.profile.display_name,
      art: gathering.user.profile.avatar_url,
      href: ~p"/gatherings/#{gathering.id}",
      # Not on the air yet: the player waits with a quiet tone and then starts by
      # itself, also in a locked phone.
      waiting: gathering.status == :scheduled
    }
  end

  @doc "A recording's name, also when its author gave it none."
  def title(%{title: title}) when title not in [nil, ""], do: title
  def title(%{kind: :audio}), do: "Untitled recording"

  @doc """
  The element that makes everything inside it about one recording or room. Put
  a `play_button/1` in it, and a `waveform/1` or `progress_line/1`.
  """
  attr :of, :any, required: true, doc: "an audio post or a live Gathering"
  attr :id, :string, required: true
  attr :tag, :string, default: "div"
  attr :class, :any, default: nil
  attr :rest, :global, include: ~w(data-autoplay data-enter data-from)
  slot :inner_block, required: true

  def playable(assigns) do
    assigns = assign(assigns, :track, track(assigns.of))

    ~H"""
    <.dynamic_tag
      tag_name={@tag}
      id={@id}
      class={@class}
      data-track={Jason.encode!(@track)}
      data-track-id={@track.id}
      data-state="idle"
      {@rest}
    >
      {render_slot(@inner_block)}
    </.dynamic_tag>
    """
  end

  attr :title, :string, required: true
  attr :size, :atom, default: :md, values: [:sm, :md, :lg]

  def play_button(assigns) do
    assigns = assign(assigns, :icon, %{sm: "size-4", md: "size-5", lg: "size-8"}[assigns.size])

    ~H"""
    <button
      type="button"
      data-play
      class={["play", "play-#{@size}"]}
      aria-label={"Play #{@title}"}
      aria-pressed="false"
    >
      <.icon name="hero-play-solid" class={["when-off", @icon]} />
      <.icon name="hero-pause-solid" class={["when-on", @icon]} />
    </button>
    """
  end

  @doc """
  The shape of a recording, filled in as it plays. Press or drag anywhere to go
  there; the arrow keys move five seconds.
  """
  attr :id, :string, required: true
  attr :bars, :list, required: true
  attr :duration_ms, :integer, default: 0
  attr :max, :integer, default: 160, doc: "fewer bars where there is less room"
  attr :class, :any, default: "h-10"

  def waveform(assigns) do
    bars = thin(assigns.bars, assigns.max)
    assigns = assign(assigns, count: length(bars), shape: shape(bars))

    ~H"""
    <div data-scrub class={["wave", @class]} {slider(@duration_ms)}>
      <svg viewBox={"0 0 #{@count} 100"} preserveAspectRatio="none" aria-hidden="true">
        <path id={@id} d={@shape} />
      </svg>
      <svg
        viewBox={"0 0 #{@count} 100"}
        preserveAspectRatio="none"
        aria-hidden="true"
        class="wave-played"
      >
        <use href={"##{@id}"} />
      </svg>
    </div>
    """
  end

  @doc "The same for a recording whose shape is not known."
  attr :duration_ms, :integer, default: 0

  def progress_line(assigns) do
    ~H"""
    <div data-scrub class="line" {slider(@duration_ms)}><span class="line-played"></span></div>
    """
  end

  defp slider(duration_ms) do
    [
      role: "slider",
      tabindex: "0",
      "aria-label": "Position",
      "aria-valuemin": "0",
      "aria-valuenow": "0",
      "aria-valuemax": to_string(div(duration_ms || 0, 1000))
    ]
  end

  # One bar per unit across, as tall as it is loud and centred on the line.
  defp shape(bars) do
    bars
    |> Enum.with_index()
    |> Enum.map_join(fn {level, at} ->
      tall = max(level, 6)
      "M#{at} #{50 - tall / 2}h.62v#{tall}h-.62z"
    end)
  end

  defp thin(bars, max) when length(bars) <= max, do: bars

  defp thin(bars, max) do
    count = length(bars)
    bars = List.to_tuple(bars)

    for i <- 0..(max - 1) do
      from = div(i * count, max)
      to = max(from, div((i + 1) * count, max) - 1)
      Enum.max(for at <- from..to, do: elem(bars, at))
    end
  end
end
