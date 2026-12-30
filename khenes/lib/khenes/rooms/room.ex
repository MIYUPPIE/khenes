defmodule Khenes.Rooms.Room do
  @moduledoc """
  One live room's memory. See `Khenes.Rooms` for what it is for.

  It holds nothing that must survive: a crash or a restart loses the last
  messages, never a recording or an account. One process per server, like the
  media pipeline it sits beside.
  """

  use GenServer, restart: :temporary

  @max_messages 50
  @max_people 24
  @batch_ms 250
  # An empty room is forgotten after this long,
  @idle_ms :timer.minutes(10)
  # unless its Gathering is still going: then its numbers are kept for the end,
  # even while nobody is there. The limit is for a Gathering that never ends.
  @forget_ms :timer.hours(12)

  def start_link(gathering_id) do
    GenServer.start_link(__MODULE__, gathering_id,
      name: {:via, Registry, {Khenes.Rooms.Registry, gathering_id}}
    )
  end

  @impl true
  def init(gathering_id) do
    {:ok,
     %{
       id: gathering_id,
       messages: [],
       totals: %{heart: 0, torch: 0},
       fresh: %{heart: 0, torch: 0},
       # monitor ref => {pid, person, arrival}; one person may hold several
       here: %{},
       seen: MapSet.new(),
       peak: 0,
       host_away?: false,
       closed?: false,
       crowd_changed?: false,
       batch: nil
     }, @idle_ms}
  end

  @impl true
  def handle_call(:snapshot, _from, room), do: reply(snapshot(room), room)

  def handle_call(:close, _from, room),
    do: reply(snapshot(room), %{room | closed?: true, host_away?: false})

  def handle_call({:join, pid, person}, _from, room) do
    room = drop(room, pid)
    arrival = System.monotonic_time()
    here = Map.put(room.here, Process.monitor(pid), {pid, person, arrival})
    seen = MapSet.put(room.seen, person.key)
    room = %{room | here: here, seen: seen, crowd_changed?: true}
    room = schedule(%{room | peak: max(room.peak, count(room))})
    reply(snapshot(room), room)
  end

  @impl true
  def handle_cast({:say, author, body}, room) do
    message = %{
      id: Ecto.UUID.generate(),
      user_id: author.user_id,
      display_name: author.name,
      avatar_url: author.avatar_url,
      host?: Map.get(author, :host?, false),
      body: body,
      at: DateTime.utc_now(:second)
    }

    broadcast(room, {:chat_message, message})
    noreply(%{room | messages: Enum.take([message | room.messages], @max_messages)})
  end

  def handle_cast({:react, kind, count}, room) do
    room
    |> Map.update!(:totals, &Map.update!(&1, kind, fn n -> n + count end))
    |> Map.update!(:fresh, &Map.update!(&1, kind, fn n -> n + count end))
    |> schedule()
    |> noreply()
  end

  def handle_cast({:host_away, away?}, room) do
    if away? != room.host_away?, do: broadcast(room, {:host_away, away?})
    noreply(%{room | host_away?: away?})
  end

  def handle_cast({:leave, pid}, room), do: room |> drop(pid) |> schedule() |> noreply()

  @impl true
  def handle_info({:DOWN, _ref, :process, pid, _reason}, room),
    do: room |> drop(pid) |> schedule() |> noreply()

  def handle_info(:batch, room) do
    if room.fresh != %{heart: 0, torch: 0} do
      broadcast(room, {:room_reactions, room.fresh, room.totals})
    end

    if room.crowd_changed? do
      broadcast(room, {:listeners, Map.take(snapshot(room), [:count, :people])})
    end

    noreply(%{room | fresh: %{heart: 0, torch: 0}, crowd_changed?: false, batch: nil})
  end

  def handle_info(:timeout, room) when room.here == %{}, do: {:stop, :normal, room}
  def handle_info(:timeout, room), do: noreply(room)

  defp drop(room, pid) do
    case Enum.find(room.here, fn {_ref, {held, _, _}} -> held == pid end) do
      nil ->
        room

      {ref, _} ->
        Process.demonitor(ref, [:flush])
        %{room | here: Map.delete(room.here, ref), crowd_changed?: true}
    end
  end

  defp schedule(%{batch: nil} = room),
    do: %{room | batch: Process.send_after(self(), :batch, @batch_ms)}

  defp schedule(room), do: room

  defp snapshot(room) do
    people = people(room)

    %{
      messages: room.messages,
      hearts: room.totals.heart,
      torches: room.totals.torch,
      listeners: MapSet.size(room.seen),
      peak: room.peak,
      count: length(people),
      host_away?: room.host_away?,
      # faces first, then the signed-out crowd as a number
      people: people |> Enum.filter(& &1.user_id) |> Enum.take(@max_people)
    }
  end

  defp people(room) do
    room.here
    |> Map.values()
    |> Enum.sort_by(fn {_pid, _person, arrival} -> arrival end)
    |> Enum.map(fn {_pid, person, _arrival} -> person end)
    |> Enum.uniq_by(& &1.key)
  end

  defp count(room), do: room |> people() |> length()

  defp broadcast(room, message),
    do: Phoenix.PubSub.broadcast(Khenes.PubSub, "gathering:#{room.id}", message)

  defp reply(value, room), do: {:reply, value, room, patience(room)}
  defp noreply(room), do: {:noreply, room, patience(room)}

  defp patience(room) do
    if room.closed? or MapSet.size(room.seen) == 0, do: @idle_ms, else: @forget_ms
  end
end
