defmodule Khenes.RoomsTest do
  use ExUnit.Case, async: true

  alias Khenes.Rooms
  alias Khenes.Rooms.Room

  setup do
    id = Ecto.UUID.generate()
    Phoenix.PubSub.subscribe(Khenes.PubSub, "gathering:#{id}")
    %{id: id}
  end

  defp person(name, key \\ nil),
    do: %{key: key || name, user_id: "user-#{name}", name: name, avatar_url: nil}

  defp guest(key), do: %{key: "guest:#{key}", user_id: nil, name: "Listener", avatar_url: nil}

  # Someone listening from another device or browser.
  defp elsewhere(id, person) do
    task =
      Task.async(fn ->
        Rooms.join(id, person)
        receive do: (:go -> :ok)
      end)

    send(self(), {:joined, task})
    task
  end

  defp gone(%Task{pid: pid} = task) do
    ref = Process.monitor(pid)
    send(pid, :go)
    Task.await(task)
    assert_receive {:DOWN, ^ref, _, _, _}
  end

  test "someone arriving late sees what was said, newest first", %{id: id} do
    :ok = Rooms.say(id, Map.put(person("Ada"), :host?, true), "  Welcome  ")
    :ok = Rooms.say(id, person("Tunde"), "Amen")
    :ok = Rooms.say(id, person("Tunde"), "   ")

    assert_receive {:chat_message, %{body: "Welcome", host?: true, display_name: "Ada"}}
    assert [%{body: "Amen", host?: false}, %{body: "Welcome"}] = Rooms.snapshot(id).messages
  end

  test "a message is cut to 500 characters", %{id: id} do
    :ok = Rooms.say(id, person("Ada"), String.duplicate("a", 900))
    assert_receive {:chat_message, %{body: body}}
    assert String.length(body) == 500
  end

  test "taps are sent out together with the running total", %{id: id} do
    for _ <- 1..6, do: Rooms.react(id, :heart, 5)
    Rooms.react(id, :torch)

    assert_receive {:room_reactions, %{heart: 30, torch: 1}, %{heart: 30, torch: 1}}, 1_000
    Rooms.react(id, :heart)
    assert_receive {:room_reactions, %{heart: 1, torch: 0}, %{heart: 31, torch: 1}}, 1_000
    refute_received {:room_reactions, _, _}
  end

  test "counts people, not tabs, and notices when they go", %{id: id} do
    room = Rooms.join(id, person("Ada"))
    assert %{count: 1, people: [%{name: "Ada"}]} = room

    second_tab = elsewhere(id, person("Ada"))
    visitor = elsewhere(id, guest("x"))

    assert_receive {:listeners, %{count: 2, people: [%{name: "Ada"}]}}, 1_000

    gone(visitor)
    gone(second_tab)
    assert_receive {:listeners, %{count: 1}}, 1_000

    :ok = Rooms.leave(id)
    assert_receive {:listeners, %{count: 0, people: []}}, 1_000
  end

  test "a host losing their connection is said once, and known to who comes later", %{id: id} do
    :ok = Rooms.host_away(id, true)
    :ok = Rooms.host_away(id, true)
    assert_receive {:host_away, true}, 1_000
    assert Rooms.join(id, person("Ada")).host_away?
    refute_received {:host_away, true}

    :ok = Rooms.host_away(id, false)
    assert_receive {:host_away, false}, 1_000
    refute Rooms.snapshot(id).host_away?
  end

  test "closing a room reports everyone who came, not who was left", %{id: id} do
    Rooms.join(id, person("Ada"))
    visitor = elsewhere(id, guest("x"))
    assert_receive {:listeners, %{count: 2}}, 1_000
    gone(visitor)
    Rooms.react(id, :torch)

    assert Rooms.close(id) == %{listeners: 2, peak_listeners: 2, hearts: 0, torches: 1}
  end

  test "an empty room waits for its Gathering to end before it is forgotten", %{id: id} do
    {:ok, room, soon} = Room.init(id)
    {:reply, _, room, _} = Room.handle_call({:join, self(), person("Ada")}, nil, room)
    {:noreply, room, much_later} = Room.handle_cast({:leave, self()}, room)
    assert much_later > soon

    assert {:reply, %{listeners: 1}, _room, ^soon} = Room.handle_call(:close, nil, room)
  end

  test "a room nobody opened closes empty, and looking does not open it", %{id: id} do
    assert Rooms.close(id) == %{listeners: 0, peak_listeners: 0, hearts: 0, torches: 0}
    assert Rooms.peek(id).count == 0
    assert Registry.lookup(Khenes.Rooms.Registry, id) == []
  end
end
