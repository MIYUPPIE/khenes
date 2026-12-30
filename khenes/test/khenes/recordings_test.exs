defmodule Khenes.RecordingsTest do
  use Khenes.DataCase, async: true

  import Khenes.AccountsFixtures

  alias Khenes.{Gatherings, Media, Recordings}

  setup do
    broadcaster = user_fixture()
    listener = user_fixture()
    {:ok, gathering} = Gatherings.create_gathering(broadcaster.id, %{"title" => "Test gathering"})
    %{listener: listener, gathering: gathering}
  end

  describe "start_recording/2" do
    test "snapshots the current head sequence as start_seq", %{listener: listener, gathering: g} do
      Media.insert_segment!(%{gathering_id: g.id, sequence: 0, filename: "a.m4s"})
      Media.insert_segment!(%{gathering_id: g.id, sequence: 1, filename: "b.m4s"})

      assert {:ok, recording} = Recordings.start_recording(listener.id, g.id)
      assert recording.start_seq == 1
      assert recording.status == :recording
    end
  end

  describe "record_from_start/2" do
    test "always starts at seq 0 regardless of the current head", %{
      listener: listener,
      gathering: g
    } do
      Media.insert_segment!(%{gathering_id: g.id, sequence: 0, filename: "a.m4s"})
      Media.insert_segment!(%{gathering_id: g.id, sequence: 5, filename: "f.m4s"})

      assert {:ok, recording} = Recordings.record_from_start(listener.id, g.id)
      assert recording.start_seq == 0
    end
  end

  describe "stop_recording/1" do
    test "snapshots end_seq, flips to processing, and enqueues a ClipBuilder job", %{
      listener: listener,
      gathering: g
    } do
      Media.insert_segment!(%{gathering_id: g.id, sequence: 0, filename: "a.m4s"})
      {:ok, recording} = Recordings.start_recording(listener.id, g.id)

      Media.insert_segment!(%{gathering_id: g.id, sequence: 1, filename: "b.m4s"})

      assert {:ok, stopped} = Recordings.stop_recording(recording)
      assert stopped.status == :processing
      assert stopped.end_seq == 1

      assert_enqueued(worker: Khenes.Workers.ClipBuilder, args: %{recording_id: stopped.id})
    end
  end

  describe "latest_for/2" do
    test "follows the newest copy through every step, and leaves failures out", %{
      listener: listener,
      gathering: g
    } do
      refute Recordings.latest_for(listener.id, g.id)

      {:ok, recording} = Recordings.start_recording(listener.id, g.id)
      assert %{status: :recording} = Recordings.latest_for(listener.id, g.id)

      {:ok, stopped} = Recordings.stop_recording(recording)
      assert %{status: :processing} = Recordings.latest_for(listener.id, g.id)

      Khenes.Repo.update!(Ecto.Changeset.change(stopped, status: :failed))
      refute Recordings.latest_for(listener.id, g.id)
    end

    # Two tabs, each pressing Record.
    test "copes with two at once", %{listener: listener, gathering: g} do
      {:ok, _} = Recordings.start_recording(listener.id, g.id)
      {:ok, _} = Recordings.record_from_start(listener.id, g.id)
      assert %{status: :recording} = Recordings.latest_for(listener.id, g.id)
    end
  end

  describe "finish_all/1" do
    test "ends every copy still being made, and only in that room", %{
      listener: listener,
      gathering: g
    } do
      {:ok, other} = Gatherings.create_gathering(listener.id, %{"title" => "Next door"})
      {:ok, mine} = Recordings.start_recording(listener.id, g.id)
      {:ok, elsewhere} = Recordings.start_recording(listener.id, other.id)

      :ok = Recordings.finish_all(g.id)
      assert Recordings.get!(mine.id).status == :processing
      assert Recordings.get!(elsewhere.id).status == :recording
      assert_enqueued(worker: Khenes.Workers.ClipBuilder, args: %{recording_id: mine.id})
    end
  end
end
