defmodule Khenes.Workers.EndAbandonedRoomsTest do
  use Khenes.DataCase, async: true

  import ExUnit.CaptureLog
  import Khenes.AccountsFixtures

  alias Khenes.{Gatherings, Media, Recordings}
  alias Khenes.Gatherings.Gathering
  alias Khenes.Media.GatheringSegment
  alias Khenes.Workers.{ArchiveGathering, ClipBuilder, EndAbandonedRooms}

  # A room that went live ten minutes ago and was last heard `ago` seconds ago.
  defp room(ago) do
    {:ok, room} = Gatherings.create_gathering(user_fixture().id, %{"title" => "Sunday"})
    :ok = Gatherings.mark_live!(room.id)
    began = DateTime.add(DateTime.utc_now(:second), -600)
    heard = DateTime.add(DateTime.utc_now(:second), -ago)

    Repo.update_all(from(g in Gathering, where: g.id == ^room.id), set: [started_at: began])
    Media.insert_segment!(%{gathering_id: room.id, sequence: 0, filename: "0.m4s"})

    Repo.update_all(from(s in GatheringSegment, where: s.gathering_id == ^room.id),
      set: [inserted_at: heard]
    )

    %{id: room.id, heard: heard}
  end

  defp run, do: capture_log(fn -> assert :ok = perform_job(EndAbandonedRooms, %{}) end)

  test "a room its server went down with ends when it was last heard, and is kept" do
    room = room(300)
    {:ok, copy} = Recordings.record_from_start(user_fixture().id, room.id)
    Phoenix.PubSub.subscribe(Khenes.PubSub, "gathering:#{room.id}")

    assert run() =~ room.id

    assert %{status: :ended, ended_at: ended_at} = Gatherings.get!(room.id)
    assert ended_at == room.heard
    assert_receive {:gathering_ended, _}
    assert_enqueued(worker: ArchiveGathering, args: %{gathering_id: room.id})
    assert_enqueued(worker: ClipBuilder, args: %{recording_id: copy.id})
  end

  test "once is enough" do
    room = room(300)
    run()
    refute run() =~ room.id
    assert [_only] = all_enqueued(worker: ArchiveGathering, args: %{gathering_id: room.id})
  end

  test "a room that is being heard, is quiet for a moment, or has a pipeline goes on" do
    [heard, pausing, running] = [room(2), room(45), room(300)]
    {:ok, _} = Registry.register(Khenes.Media.GatheringRegistry, running.id, nil)

    log = run()

    for room <- [heard, pausing, running] do
      assert Gatherings.get!(room.id).status == :live
      refute log =~ room.id
    end
  end

  test "a room that never made a sound ended when it began" do
    room = room(300)
    Repo.delete_all(from s in GatheringSegment, where: s.gathering_id == ^room.id)
    run()
    assert %{status: :ended, started_at: at, ended_at: at} = Gatherings.get!(room.id)
  end

  test "it is on the timetable" do
    {_, cron} =
      :khenes
      |> Application.fetch_env!(Oban)
      |> Keyword.fetch!(:plugins)
      |> List.keyfind(Oban.Plugins.Cron, 0)

    assert {"* * * * *", EndAbandonedRooms} in cron[:crontab]
  end
end
