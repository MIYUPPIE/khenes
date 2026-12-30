defmodule Khenes.Media.GatheringPipelineTest do
  use Khenes.DataCase, async: true

  import Khenes.AccountsFixtures

  alias Khenes.Gatherings
  alias Khenes.Media.GatheringPipeline

  describe "stop/1 when no pipeline is registered (never connected, or already crashed)" do
    test "a live Gathering is marked ended, listeners are notified, and it's archived" do
      user = user_fixture()
      {:ok, gathering} = Gatherings.create_gathering(user.id, %{"title" => "Sunday service"})
      Gatherings.mark_live!(gathering.id)

      Phoenix.PubSub.subscribe(Khenes.PubSub, "gathering:#{gathering.id}")

      assert :ok = GatheringPipeline.stop(gathering.id)

      assert Gatherings.get!(gathering.id).status == :ended
      assert_receive {:gathering_ended, id}
      assert id == gathering.id

      assert_enqueued(
        worker: Khenes.Workers.ArchiveGathering,
        args: %{gathering_id: gathering.id}
      )
    end

    test "a scheduled Gathering that never went live is simply cancelled" do
      user = user_fixture()
      {:ok, gathering} = Gatherings.create_gathering(user.id, %{"title" => "Never started"})

      assert :ok = GatheringPipeline.stop(gathering.id)

      assert Gatherings.get!(gathering.id).status == :ended
    end

    test "calling it again on an already-ended Gathering is a no-op — no duplicate archive job" do
      user = user_fixture()
      {:ok, gathering} = Gatherings.create_gathering(user.id, %{"title" => "Sunday service"})
      Gatherings.mark_live!(gathering.id)

      GatheringPipeline.stop(gathering.id)
      GatheringPipeline.stop(gathering.id)

      jobs =
        all_enqueued(worker: Khenes.Workers.ArchiveGathering, args: %{gathering_id: gathering.id})

      assert length(jobs) == 1
    end
  end

  describe "stop/1 when a pipeline is registered" do
    test "delegates to it via Membrane.Pipeline.call/2 instead of ending it directly" do
      user = user_fixture()
      {:ok, gathering} = Gatherings.create_gathering(user.id, %{"title" => "Sunday service"})
      Gatherings.mark_live!(gathering.id)

      test_pid = self()
      {:ok, _pid} = FakePipeline.start_link(gathering_id: gathering.id, test_pid: test_pid)

      assert :ok = GatheringPipeline.stop(gathering.id)

      assert_receive {:got_call, :stop_broadcast}

      # FakePipeline is a bare echo stub — it doesn't run the real
      # end_gathering_once/1 side effects a real pipeline's own
      # handle_call(:stop_broadcast, ...) would. Status staying :live
      # here proves stop/1 delegated rather than ending it twice over.
      assert Gatherings.get!(gathering.id).status == :live
    end
  end

  # The rest of an ending needs a real encoder and is checked in a browser:
  # scripts/browser/studio.mjs measures the recording against the time on air.
  describe "how long a Gathering was on the air" do
    setup do
      {:ok, gathering} = Gatherings.create_gathering(user_fixture().id, %{"title" => "Prayer"})
      Gatherings.mark_live!(gathering.id)
      gone = spawn(fn -> :ok end)

      %{
        gathering: gathering,
        state: %{gathering_id: gathering.id, client_ref: gone, stopped_at: nil}
      }
    end

    test "until End was pressed, not until the last words were written", context do
      %{gathering: gathering, state: state} = context
      assert {[reply: :ok], state} = GatheringPipeline.handle_call(:stop_broadcast, %{}, state)
      pressed = state.stopped_at
      assert %DateTime{} = pressed

      # Pressed again in another tab: the first one counts.
      earlier = DateTime.add(pressed, -5)

      {_, state} =
        GatheringPipeline.handle_call(:stop_broadcast, %{}, %{state | stopped_at: earlier})

      assert state.stopped_at == earlier

      assert {[terminate: :normal], _} =
               GatheringPipeline.handle_child_notification(:end_of_stream, :hls, %{}, state)

      assert %{status: :ended, ended_at: ^earlier} = Gatherings.get!(gathering.id)
    end

    test "until they were last heard, when their connection never came back", context do
      %{gathering: gathering, state: state} = context
      heard = DateTime.add(DateTime.utc_now(:second), -60)
      {[], state} = GatheringPipeline.handle_info({:off_air_since, heard}, %{}, state)
      GatheringPipeline.handle_child_notification(:end_of_stream, :hls, %{}, state)
      assert Gatherings.get!(gathering.id).ended_at == heard
    end

    test "an ending that hangs is cut short, with everyone's copy", context do
      %{gathering: gathering, state: state} = context
      listener = user_fixture()
      {:ok, copy} = Khenes.Recordings.record_from_start(listener.id, gathering.id)

      assert {[terminate: :normal], _} = GatheringPipeline.handle_info(:goodbye, %{}, state)
      assert Gatherings.get!(gathering.id).status == :ended
      assert Khenes.Recordings.get!(copy.id).status == :processing
    end
  end
end
