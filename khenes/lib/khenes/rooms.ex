defmodule Khenes.Rooms do
  @moduledoc """
  What happens around a live Gathering: who is listening, what they are saying
  and how they are reacting. The audio itself is `Khenes.Media`'s business.

  Each room is one process (`Khenes.Rooms.Room`) that remembers the last
  messages and the tallies while people are there, and forgets them once the
  room is over. Pages subscribe to the Gathering's topic and receive:

    * `{:chat_message, message}`
    * `{:room_reactions, %{heart: n, torch: n}, totals}`: new taps since the
      last batch, and the running totals
    * `{:listeners, %{count: n, people: [person]}}`
    * `{:host_away, boolean}`: the host lost their connection, or is back

  Reactions and arrivals are batched, so a thousand people tapping at once is
  four messages a second to each page and not a thousand.
  """

  alias Khenes.Rooms.Room

  @empty %{
    messages: [],
    hearts: 0,
    torches: 0,
    listeners: 0,
    peak: 0,
    count: 0,
    people: [],
    host_away?: false
  }

  @type person :: %{
          key: String.t(),
          user_id: Ecto.UUID.t() | nil,
          name: String.t(),
          avatar_url: String.t() | nil
        }

  @doc "The room as it stands, for someone who has just walked in. Opens it if needed."
  def snapshot(gathering_id), do: call(gathering_id, :snapshot)

  @doc "The same without opening it, for a page that is only being drawn."
  def peek(gathering_id), do: ask(gathering_id, :snapshot)

  # Asks a room that may not be open, which is then as good as empty.
  defp ask(gathering_id, message) do
    case Registry.lookup(Khenes.Rooms.Registry, gathering_id) do
      [{_pid, _}] -> call(gathering_id, message)
      [] -> @empty
    end
  end

  @doc """
  Says something in the room. `author` is a `t:person/0`, with `host?: true` for
  the broadcaster. Blank messages are ignored.
  """
  def say(gathering_id, author, body) do
    case body |> String.trim() |> String.slice(0, 500) do
      "" -> :ok
      body -> cast(gathering_id, {:say, author, body})
    end
  end

  def react(gathering_id, kind, count \\ 1) when kind in [:heart, :torch] and count > 0,
    do: cast(gathering_id, {:react, kind, count})

  @doc """
  Counts the calling process as a listener until it exits or leaves. The same
  person in two places is one listener.
  """
  def join(gathering_id, person), do: call(gathering_id, {:join, self(), person})

  def leave(gathering_id), do: cast(gathering_id, {:leave, self()})

  @doc "Tells the room that its host lost their connection, or that they are back."
  def host_away(gathering_id, away?), do: cast(gathering_id, {:host_away, away?})

  @doc """
  Closes the books on a room and returns how it went. People may stay and talk;
  the process stops on its own once they have gone.
  """
  def close(gathering_id), do: gathering_id |> ask(:close) |> added_up()

  @doc "How it is going so far, in the same words as `close/1`."
  def tally(gathering_id), do: gathering_id |> peek() |> added_up()

  defp added_up(room) do
    %{
      listeners: room.listeners,
      peak_listeners: room.peak,
      hearts: room.hearts,
      torches: room.torches
    }
  end

  defp cast(gathering_id, message) do
    gathering_id |> room() |> GenServer.cast(message)
  end

  # A room can stop between finding it and calling it; the page then gets an
  # empty room rather than an error, and the next call opens a new one.
  defp call(gathering_id, message) do
    gathering_id |> room() |> GenServer.call(message)
  catch
    :exit, _ -> @empty
  end

  defp room(gathering_id) do
    case DynamicSupervisor.start_child(Khenes.Rooms.Supervisor, {Room, gathering_id}) do
      {:ok, pid} -> pid
      {:error, {:already_started, pid}} -> pid
    end
  end
end
