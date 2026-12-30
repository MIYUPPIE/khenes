defmodule KhenesWeb.RoomComponents do
  @moduledoc """
  The pieces of a live room that the listener's page and the host's studio
  share: who is here, what is being said, and how it went.
  """
  use Phoenix.Component

  use Phoenix.VerifiedRoutes,
    endpoint: KhenesWeb.Endpoint,
    router: KhenesWeb.Router,
    statics: KhenesWeb.static_paths()

  import KhenesWeb.CoreComponents, only: [icon: 1]
  import KhenesWeb.KhenesComponents, only: [avatar: 1, format_duration: 1, plural: 2, plural: 3]

  @doc "A live room in a list, from `KhenesWeb.OnAir`: the whole line is the door."
  attr :room, :map, required: true

  def room_row(assigns) do
    assigns = assign(assigns, gathering: assigns.room.gathering, count: assigns.room.count)

    ~H"""
    <.link id={"room-#{@gathering.id}"} navigate={~p"/gatherings/#{@gathering.id}"} class="row">
      <.avatar
        avatar_url={@gathering.user.profile.avatar_url}
        display_name={@gathering.user.profile.display_name}
        size="size-12"
      />
      <span class="flex-1 min-w-0">
        <span class="row-title block truncate">{@gathering.title}</span>
        <span class="meta flex items-center gap-3">
          <span class="live">Live</span>
          <span class="truncate">{@gathering.user.profile.display_name}</span>
          <span :if={@count > 0} class="shrink-0 tabular-nums">
            <span data-count>{@count}</span> listening
          </span>
        </span>
      </span>
      <span class="btn btn-sm shrink-0">Join</span>
    </.link>
    """
  end

  @doc "The people in a room: a few faces. How many there are is said in words next to it."
  attr :people, :list, required: true, doc: "see `Khenes.Rooms`"
  attr :most, :integer, default: 6

  def faces(assigns) do
    ~H"""
    <span :if={@people != []} class="faces">
      <.link
        :for={person <- Enum.take(@people, @most)}
        navigate={~p"/profile/#{person.user_id}"}
        title={person.name}
        aria-label={person.name}
        class="rounded-full"
      >
        <.avatar avatar_url={person.avatar_url} display_name={person.name} size="size-9" />
      </.link>
    </span>
    """
  end

  @doc """
  What is being said in the room. The latest message sits at the bottom, by the
  box you answer in. Someone who is not signed in reads along and is asked to
  join before they type, not after.
  """
  attr :messages, :any, required: true, doc: "the :chat stream"
  attr :can_talk?, :boolean, default: true
  attr :class, :any, default: "h-80"

  def chat_panel(assigns) do
    ~H"""
    <div class="flex flex-col gap-3 min-h-0">
      <div
        id="chat-messages"
        phx-update="stream"
        class={["overflow-y-auto overscroll-contain flex flex-col-reverse gap-3", @class]}
        role="log"
        aria-label="Room chat"
        tabindex="0"
      >
        <p id="chat-empty" class="hidden only:block meta m-auto max-w-56 text-center leading-relaxed">
          Nothing said yet. Messages disappear when the room closes.
        </p>
        <div
          :for={{id, message} <- @messages}
          id={id}
          data-message
          class="flex items-start gap-2.5 text-sm"
        >
          <.avatar
            avatar_url={message.avatar_url}
            display_name={message.display_name}
            size="size-7"
          />
          <p class="min-w-0 leading-relaxed break-words">
            <span class="font-semibold">{message.display_name}</span>
            <span :if={message.host?} class="tag">Host</span>
            {message.body}
          </p>
        </div>
      </div>

      <form :if={@can_talk?} id="chat-form" phx-submit="send_chat" class="flex items-center gap-2">
        <input
          type="text"
          name="body"
          placeholder="Say something to the room"
          aria-label="Say something to the room"
          autocomplete="off"
          enterkeyhint="send"
          maxlength="500"
          required
          class="field flex-1 min-w-0"
        />
        <button type="submit" class="btn btn-icon-lg" aria-label="Send">
          <.icon name="hero-paper-airplane" class="size-5" />
        </button>
      </form>
      <p :if={!@can_talk?} class="note">
        <.link navigate={~p"/users/log-in"} class="link">Log in</.link>
        or <.link navigate={~p"/users/register"} class="link">create an account</.link>
        to talk in the room.
      </p>
    </div>
    """
  end

  @doc """
  Captions as they are heard, newest at the bottom, then the finished
  transcript that replaces them once the Gathering is over. `segments` is
  newest first.
  """
  attr :segments, :list, required: true
  attr :gathering_id, :string, required: true
  attr :finalized?, :boolean, default: false
  attr :waiting, :string, default: "Captions will appear here once someone starts talking."
  attr :class, :any, default: "h-48"

  def transcript(assigns) do
    ~H"""
    <div class="space-y-3">
      <div
        id="transcript-segments"
        class={["overflow-y-auto overscroll-contain flex flex-col-reverse gap-2", @class]}
        tabindex="0"
        aria-label="Captions"
      >
        <p :for={segment <- @segments} class="text-sm leading-relaxed">
          <span class="meta tabular-nums mr-2">{format_duration(segment.start_ms)}</span>{segment.text}
        </p>
        <p :if={@segments == []} class="meta m-auto text-center">{@waiting}</p>
      </div>

      <.link
        :if={@segments != []}
        id="download-transcript"
        href={~p"/gatherings/#{@gathering_id}/transcript.srt"}
        class="link inline-flex items-center gap-1.5 text-sm"
      >
        <.icon name="hero-arrow-down-tray" />
        Download {if @finalized?, do: "transcript", else: "captions so far"} (.srt)
      </.link>
    </div>
    """
  end

  @doc "How long a Gathering was on air, or has been, in milliseconds."
  def on_air_ms(%{started_at: nil}), do: 0

  def on_air_ms(%{started_at: started_at, ended_at: ended_at}),
    do: DateTime.diff(ended_at || DateTime.utc_now(), started_at, :millisecond)

  @doc "What a finished Gathering added up to."
  attr :gathering, :map, required: true
  slot :inner_block, doc: "more figures, each a figure/1"

  def tally(assigns) do
    ~H"""
    <dl
      id="tally"
      class="grid grid-cols-3 sm:grid-cols-[repeat(auto-fit,minmax(6rem,1fr))] gap-x-6 border-y border-rule py-3"
    >
      <.figure value={format_duration(on_air_ms(@gathering))} label="on air" />
      <.figure value={@gathering.listeners} label={plural(@gathering.listeners, "listener")} />
      <.figure value={@gathering.peak_listeners} label="most at once" />
      <.figure value={@gathering.hearts} label={plural(@gathering.hearts, "heart")} />
      <.figure value={@gathering.torches} label={plural(@gathering.torches, "torch", "torches")} />
      {render_slot(@inner_block)}
    </dl>
    """
  end

  attr :value, :any, required: true
  attr :label, :string, required: true

  def figure(assigns) do
    ~H"""
    <div class="py-3 flex flex-col-reverse justify-end">
      <dt class="meta mt-1">{@label}</dt>
      <dd class="font-serif text-3xl leading-none tabular-nums">{@value}</dd>
    </div>
    """
  end
end
