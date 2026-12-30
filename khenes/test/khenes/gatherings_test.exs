defmodule Khenes.GatheringsTest do
  use Khenes.DataCase, async: true

  import Khenes.AccountsFixtures

  alias Khenes.Gatherings

  describe "create_gathering/2" do
    test "creates a scheduled gathering with a unique stream key" do
      user = user_fixture()

      assert {:ok, gathering} =
               Gatherings.create_gathering(user.id, %{"title" => "Sunday service"})

      assert gathering.status == :scheduled
      assert gathering.title == "Sunday service"
      assert is_binary(gathering.stream_key)
      assert byte_size(gathering.stream_key) > 16
    end

    test "two gatherings never share a stream key" do
      user = user_fixture()
      {:ok, a} = Gatherings.create_gathering(user.id, %{"title" => "First"})
      {:ok, b} = Gatherings.create_gathering(user.id, %{"title" => "Second"})

      refute a.stream_key == b.stream_key
    end

    test "requires a title" do
      user = user_fixture()
      assert {:error, changeset} = Gatherings.create_gathering(user.id, %{"title" => ""})
      assert %{title: ["can't be blank"]} = errors_on(changeset)
    end
  end

  describe "get_by_stream_key/1" do
    test "finds the gathering, nil when the key is unknown" do
      user = user_fixture()
      {:ok, gathering} = Gatherings.create_gathering(user.id, %{"title" => "Sunday service"})

      found = Gatherings.get_by_stream_key(gathering.stream_key)
      assert found.id == gathering.id
      assert Gatherings.get_by_stream_key("no-such-key") == nil
    end
  end

  describe "mark_live!/1 and mark_ended!/1" do
    test "flips status and stamps started_at / ended_at" do
      user = user_fixture()
      {:ok, gathering} = Gatherings.create_gathering(user.id, %{"title" => "Sunday service"})

      :ok = Gatherings.mark_live!(gathering.id)
      live = Gatherings.get!(gathering.id)
      assert live.status == :live
      assert live.started_at

      :ok = Gatherings.mark_ended!(gathering.id)
      ended = Gatherings.get!(gathering.id)
      assert ended.status == :ended
      assert ended.ended_at
    end
  end

  describe "ingest_url/1 and manifest_url/1" do
    test "builds the rtmp ingest url from the stream key" do
      user = user_fixture()
      {:ok, gathering} = Gatherings.create_gathering(user.id, %{"title" => "Sunday service"})

      assert Gatherings.ingest_url(gathering) =~ "rtmp://"
      assert Gatherings.ingest_url(gathering) =~ gathering.stream_key
    end

    test "builds the HLS manifest url from the gathering id" do
      user = user_fixture()
      {:ok, gathering} = Gatherings.create_gathering(user.id, %{"title" => "Sunday service"})

      assert Gatherings.manifest_url(gathering) == "/media/gatherings/#{gathering.id}/index.m3u8"
    end
  end

  describe "server_url/0" do
    test "is the ingest url's app path with the stream key removed" do
      user = user_fixture()
      {:ok, gathering} = Gatherings.create_gathering(user.id, %{"title" => "Sunday service"})

      assert Gatherings.server_url() <> "/#{gathering.stream_key}" ==
               Gatherings.ingest_url(gathering)
    end

    test "never contains a stream key, so pasting it alone into OBS's Server field can't leak one" do
      user = user_fixture()
      {:ok, gathering} = Gatherings.create_gathering(user.id, %{"title" => "Sunday service"})

      refute Gatherings.server_url() =~ gathering.stream_key
    end
  end

  describe "list_live/0" do
    test "returns only gatherings currently live" do
      user = user_fixture()
      {:ok, scheduled} = Gatherings.create_gathering(user.id, %{"title" => "Not yet"})
      {:ok, live} = Gatherings.create_gathering(user.id, %{"title" => "Live now"})
      {:ok, ended} = Gatherings.create_gathering(user.id, %{"title" => "Already done"})

      :ok = Gatherings.mark_live!(live.id)
      :ok = Gatherings.mark_live!(ended.id)
      :ok = Gatherings.mark_ended!(ended.id)

      ids = Gatherings.list_live() |> Enum.map(& &1.id)
      assert ids == [live.id]
      refute scheduled.id in ids
      refute ended.id in ids
    end
  end

  describe "rooms" do
    test "a room whose encoder vanished drops off the list, and comes back with the sound" do
      {:ok, room} = Gatherings.create_gathering(user_fixture().id, %{"title" => "Cut off"})
      :ok = Gatherings.mark_live!(room.id)
      long_ago = DateTime.add(DateTime.utc_now(:second), -300)

      Khenes.Repo.update_all(Khenes.Gatherings.Gathering, set: [started_at: long_ago])
      assert Gatherings.list_live() == []

      Khenes.Media.insert_segment!(%{gathering_id: room.id, sequence: 0, filename: "0.m4s"})
      assert [%{title: "Cut off"}] = Gatherings.list_live()
    end

    test "a room that never went live can be thrown away, one that did cannot" do
      user = user_fixture()
      {:ok, room} = Gatherings.create_gathering(user.id, %{"title" => "Changed my mind"})
      assert Gatherings.history(user.id) == []

      :ok = Gatherings.discard(room)
      assert Gatherings.get_active_for_user(user.id) == nil
      assert Gatherings.count_for_user(user.id) == 0

      {:ok, live} = Gatherings.create_gathering(user.id, %{"title" => "On air"})
      :ok = Gatherings.mark_live!(live.id)
      assert {:error, :used} = Gatherings.discard(live)
      assert Gatherings.get!(live.id).status == :live
      assert Gatherings.count_for_user(user.id) == 1
    end

    test "a host's own history has what went on air and is over, latest first" do
      user = user_fixture()

      for {title, minutes, status} <- [
            {"Prayer", 40, :ended},
            {"Choir", 30, :ended},
            {"Vigil", 20, :ended},
            {"On now", 10, :live}
          ] do
        {:ok, room} = Gatherings.create_gathering(user.id, %{"title" => title})
        started_at = DateTime.add(DateTime.utc_now(:second), -minutes, :minute)
        Khenes.Repo.update!(Ecto.Changeset.change(room, started_at: started_at, status: status))
      end

      {:ok, _never_used} = Gatherings.create_gathering(user.id, %{"title" => "Not yet"})

      assert Enum.map(Gatherings.history(user.id), & &1.title) == ["Vigil", "Choir", "Prayer"]
      assert Enum.map(Gatherings.history(user.id, 1), & &1.title) == ["Vigil"]
      assert Gatherings.history(user_fixture().id) == []
    end

    test "renaming reaches everyone in the room, and a blank name is refused" do
      {:ok, room} = Gatherings.create_gathering(user_fixture().id, %{"title" => "Sunady"})
      Phoenix.PubSub.subscribe(Khenes.PubSub, "gathering:#{room.id}")

      assert {:ok, %{title: "Sunday"}} = Gatherings.rename(room, "Sunday")
      assert_receive {:gathering_renamed, "Sunday"}
      assert {:error, _} = Gatherings.rename(room, " ")
    end

    test "a room going live, changing its name and ending is announced to every list" do
      {:ok, room} = Gatherings.create_gathering(user_fixture().id, %{"title" => "Dawn"})
      Phoenix.PubSub.subscribe(Khenes.PubSub, "gatherings")
      # Other tests open rooms as well, so look for this one by what is listed.
      listed = fn ->
        assert_receive :rooms_changed
        Enum.find(Gatherings.list_live(), &(&1.id == room.id))
      end

      :ok = Gatherings.mark_live!(room.id)
      assert %{title: "Dawn"} = listed.()
      {:ok, _} = Gatherings.rename(room, "Sunrise")
      assert %{title: "Sunrise"} = listed.()
      :ok = Gatherings.mark_ended!(room.id)
      assert listed.() == nil
    end

    test "a room ends once" do
      {:ok, room} = Gatherings.create_gathering(user_fixture().id, %{"title" => "Evening"})
      :ok = Gatherings.mark_live!(room.id)
      first = DateTime.add(DateTime.utc_now(:second), -60)

      assert :ok = Gatherings.mark_ended!(room.id, first)
      assert :already_ended = Gatherings.mark_ended!(room.id)
      assert Gatherings.get!(room.id).ended_at == first
    end

    test "what was written down on the way is not lost with the server" do
      {:ok, room} = Gatherings.create_gathering(user_fixture().id, %{"title" => "Evening"})
      :ok = Gatherings.mark_live!(room.id)

      :ok =
        Gatherings.keep_tally(room.id, %{listeners: 7, peak_listeners: 5, hearts: 9, torches: 2})

      # The room has been opened again since, and knows of one person only.
      Khenes.Rooms.join(room.id, %{key: "a", user_id: nil, name: "Listener", avatar_url: nil})
      :ok = Gatherings.mark_ended!(room.id)

      assert %{listeners: 7, peak_listeners: 5, hearts: 9, torches: 2} = Gatherings.get!(room.id)
    end

    test "ending a room keeps how it went" do
      {:ok, room} = Gatherings.create_gathering(user_fixture().id, %{"title" => "Evening"})
      :ok = Gatherings.mark_live!(room.id)

      Khenes.Rooms.join(room.id, %{key: "a", user_id: nil, name: "Listener", avatar_url: nil})
      Khenes.Rooms.react(room.id, :heart)
      :ok = Gatherings.mark_ended!(room.id)

      assert %{listeners: 1, peak_listeners: 1, hearts: 1, torches: 0} = Gatherings.get!(room.id)
    end
  end

  describe "get_active_for_user/1" do
    test "returns a scheduled gathering" do
      user = user_fixture()
      {:ok, gathering} = Gatherings.create_gathering(user.id, %{"title" => "Sunday service"})

      assert Gatherings.get_active_for_user(user.id).id == gathering.id
    end

    test "returns a live gathering" do
      user = user_fixture()
      {:ok, gathering} = Gatherings.create_gathering(user.id, %{"title" => "Sunday service"})
      :ok = Gatherings.mark_live!(gathering.id)

      assert Gatherings.get_active_for_user(user.id).id == gathering.id
    end

    test "ignores an ended gathering" do
      user = user_fixture()
      {:ok, gathering} = Gatherings.create_gathering(user.id, %{"title" => "Sunday service"})
      :ok = Gatherings.mark_live!(gathering.id)
      :ok = Gatherings.mark_ended!(gathering.id)

      assert Gatherings.get_active_for_user(user.id) == nil
    end

    test "returns the most recently created active gathering" do
      user = user_fixture()
      {:ok, older} = Gatherings.create_gathering(user.id, %{"title" => "First"})
      {:ok, newer} = Gatherings.create_gathering(user.id, %{"title" => "Second"})

      # inserted_at has second-level precision, so two gatherings created
      # back-to-back in the same test can otherwise tie — backdate `older`
      # to make the ordering assertion deterministic without a real sleep.
      one_minute_ago = DateTime.add(DateTime.utc_now(:second), -60, :second)

      Ecto.Query.from(g in Khenes.Gatherings.Gathering, where: g.id == ^older.id)
      |> Khenes.Repo.update_all(set: [inserted_at: one_minute_ago])

      assert Gatherings.get_active_for_user(user.id).id == newer.id
      refute Gatherings.get_active_for_user(user.id).id == older.id
    end

    test "never returns another user's gathering" do
      alice = user_fixture()
      bob = user_fixture()
      {:ok, _} = Gatherings.create_gathering(bob.id, %{"title" => "Bob's broadcast"})

      assert Gatherings.get_active_for_user(alice.id) == nil
    end

    test "nil when the user has no gatherings at all" do
      user = user_fixture()
      assert Gatherings.get_active_for_user(user.id) == nil
    end
  end

  describe "count_for_user/1" do
    test "counts a user's own gatherings regardless of status" do
      alice = user_fixture()
      bob = user_fixture()
      {:ok, _} = Gatherings.create_gathering(alice.id, %{"title" => "One"})
      {:ok, ended} = Gatherings.create_gathering(alice.id, %{"title" => "Two"})
      :ok = Gatherings.mark_live!(ended.id)
      :ok = Gatherings.mark_ended!(ended.id)
      {:ok, _} = Gatherings.create_gathering(bob.id, %{"title" => "Not alice's"})

      assert Gatherings.count_for_user(alice.id) == 2
      assert Gatherings.count_for_user(bob.id) == 1
    end
  end
end
