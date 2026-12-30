defmodule KhenesWeb.GatheringLive.Room do
  @moduledoc """
  The room as both sides see it: the listener's page and the host's studio show
  the same people, chat, reactions and captions, so both get them from here.

  `enter/3` joins a page to a Gathering. It handles the room's messages and the
  chat and reaction events itself (through lifecycle hooks), and keeps:

    * `@room`: `%{count: n, people: [person], hearts: n, torches: n, host_away?: bool}`
    * `@streams.chat`: messages, newest first
    * `@segments` and `@finalized?`: captions, newest first
  """

  import Phoenix.Component, only: [assign: 2, update: 3]
  import Phoenix.LiveView

  alias Khenes.{Rooms, Transcripts}

  @max_chat 100
  @max_segments 100
  @tap_ms 150

  @doc """
  Options: `:person` (see `KhenesWeb.Visitor`), and `:as`:

    * `:listener` is counted
    * `:host` talks as the host and is not counted
    * `:reader` came after it was over; they only follow what is still to come,
      such as the recording
  """
  def enter(socket, gathering, opts) do
    role = Keyword.fetch!(opts, :as)
    person = Map.put(opts[:person], :host?, role == :host)
    if connected?(socket), do: subscribe(gathering.id)

    room =
      case connected?(socket) && role do
        :listener -> Rooms.join(gathering.id, Map.delete(person, :host?))
        :host -> Rooms.snapshot(gathering.id)
        _ -> Rooms.peek(gathering.id)
      end

    socket
    |> assign(
      person: person,
      room: Map.take(room, [:count, :people, :hearts, :torches, :host_away?]),
      tapped_at: nil
    )
    |> stream(:chat, room.messages, reset: true)
    |> assign_transcript(gathering.id)
    |> attach(gathering.id)
  end

  @doc "Stops following a room, for a host who opens another from the same page."
  def leave(socket, gathering) do
    for t <- topics(gathering.id), do: Phoenix.PubSub.unsubscribe(Khenes.PubSub, t)

    socket
    |> detach_hook(:room, :handle_info)
    |> detach_hook(:room, :handle_event)
  end

  defp attach(socket, id) do
    socket
    |> attach_hook(:room, :handle_info, &info(&1, &2, id))
    |> attach_hook(:room, :handle_event, &event(&1, &2, &3, id))
  end

  defp subscribe(id),
    do: for(topic <- topics(id), do: Phoenix.PubSub.subscribe(Khenes.PubSub, topic))

  defp topics(id), do: ["gathering:#{id}", "gathering:#{id}:transcript"]

  # ── What happens in the room ──────────────────────────────────────────

  defp info({:chat_message, message}, socket, _id),
    do: {:halt, stream_insert(socket, :chat, message, at: 0, limit: @max_chat)}

  defp info({:listeners, crowd}, socket, _id),
    do: {:halt, update(socket, :room, &Map.merge(&1, crowd))}

  defp info({:host_away, away?}, socket, _id),
    do: {:halt, update(socket, :room, &%{&1 | host_away?: away?})}

  defp info({:room_reactions, fresh, totals}, socket, _id) do
    {:halt,
     socket
     |> update(:room, &%{&1 | hearts: totals.heart, torches: totals.torch})
     |> push_event("reacted", fresh)}
  end

  defp info({:transcript_segment, segment}, socket, _id),
    do: {:halt, update(socket, :segments, &Enum.take([segment | &1], @max_segments))}

  defp info({:transcript_finalized, _id}, socket, id), do: {:halt, assign_transcript(socket, id)}

  defp info(_message, socket, _id), do: {:cont, socket}

  # ── What this page does in it ─────────────────────────────────────────

  defp event("send_chat", %{"body" => body}, socket, id) do
    if socket.assigns.person.user_id do
      Rooms.say(id, socket.assigns.person, body)
      {:halt, push_event(socket, "reset", %{id: "chat-form"})}
    else
      {:halt, push_navigate(socket, to: "/users/log-in")}
    end
  end

  # Taps arrive gathered up, three times a second (RoomStage in hooks/index.js).
  # Anything faster is not a thumb.
  defp event("react", taps, socket, id) do
    now = System.monotonic_time(:millisecond)
    last = socket.assigns.tapped_at

    if last == nil or now - last >= @tap_ms do
      for kind <- [:heart, :torch], n = taps[to_string(kind)], is_integer(n) and n > 0 do
        Rooms.react(id, kind, min(n, 10))
      end
    end

    {:halt, assign(socket, tapped_at: now)}
  end

  defp event(_event, _params, socket, _id), do: {:cont, socket}

  defp assign_transcript(socket, id) do
    segments = id |> Transcripts.list_for_gathering() |> Enum.take(-@max_segments)

    assign(socket,
      segments: Enum.reverse(segments),
      finalized?: Transcripts.finalized?(id)
    )
  end
end
