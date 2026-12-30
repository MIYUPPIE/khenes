defmodule Khenes.Media.SegmentStorageTest do
  use Khenes.DataCase, async: true

  import Khenes.AccountsFixtures

  alias Khenes.{Gatherings, Media, Rooms}
  alias Khenes.Media.SegmentStorage

  @moduletag :tmp_dir

  setup %{tmp_dir: dir} do
    {:ok, room} = Gatherings.create_gathering(user_fixture().id, %{"title" => "Evening"})
    :ok = Gatherings.mark_live!(room.id)
    %{room: room, storage: %SegmentStorage{gathering_id: room.id, directory: dir}}
  end

  defp store(storage, name) do
    kind = %{mode: :binary, type: :segment}
    {:ok, storage} = SegmentStorage.store(nil, name, "sound of #{name}", %{}, kind, storage)
    storage
  end

  test "every piece is written, numbered and announced", %{room: room, storage: storage} = c do
    Phoenix.PubSub.subscribe(Khenes.PubSub, "gathering:#{room.id}:segments")
    storage |> store("a.m4s") |> store("b.m4s")

    assert_receive {:segment, 0}
    assert_receive {:segment, 1}
    assert File.read!(Path.join(c.tmp_dir, "b.m4s")) == "sound of b.m4s"
    assert [%{filename: "a.m4s"}, %{filename: "b.m4s"}] = Media.segments_in_range(room.id, 0, 9)
  end

  test "with each piece, how the room is doing is written down", c do
    storage = store(c.storage, "a.m4s")
    assert %{listeners: 0} = Gatherings.get!(c.room.id)

    Rooms.join(c.room.id, %{key: "a", user_id: nil, name: "Listener", avatar_url: nil})
    Rooms.react(c.room.id, :heart, 3)
    store(storage, "b.m4s")

    assert %{status: :live, listeners: 1, peak_listeners: 1, hearts: 3} =
             Gatherings.get!(c.room.id)
  end
end
