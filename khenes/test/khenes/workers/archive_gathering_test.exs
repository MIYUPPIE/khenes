defmodule Khenes.Workers.ArchiveGatheringTest do
  use Khenes.DataCase, async: true

  import Khenes.AccountsFixtures
  import Khenes.MediaFixtures

  alias Khenes.{Gatherings, Posts}
  alias Khenes.Workers.ArchiveGathering

  test "builds the replay clip and creates an audio Post on the broadcaster's profile" do
    broadcaster = user_fixture()
    {:ok, gathering} = Gatherings.create_gathering(broadcaster.id, %{"title" => "Sunday service"})
    write_synthetic_segments!(gathering.id, duration_seconds: 2)

    assert :ok = perform_job(ArchiveGathering, %{"gathering_id" => gathering.id})

    assert [post] = Posts.list_for_user(broadcaster.id)
    assert post.kind == :audio
    assert post.title == "Sunday service"
    assert_in_delta post.duration_ms, 2000, 300
    assert [media] = post.media
    assert media.kind == :audio
    assert media.url == "/media/gatherings/#{gathering.id}/replay.m4a"
  end

  test "the replay has a waveform, belongs to its room, and is announced there once" do
    broadcaster = user_fixture()
    {:ok, gathering} = Gatherings.create_gathering(broadcaster.id, %{"title" => "Evening"})
    write_synthetic_segments!(gathering.id, duration_seconds: 2)
    Phoenix.PubSub.subscribe(Khenes.PubSub, "gathering:#{gathering.id}")

    assert Posts.replay_of(gathering.id) == nil
    assert :ok = perform_job(ArchiveGathering, %{"gathering_id" => gathering.id})

    assert_receive {:replay_ready, _, post_id}
    assert %{id: ^post_id, waveform: [_ | _]} = Posts.replay_of(gathering.id)

    # a retried job must not publish it twice
    assert :ok = perform_job(ArchiveGathering, %{"gathering_id" => gathering.id})
    assert [_only] = Posts.list_for_user(broadcaster.id)
  end

  test "recordings from before waveforms existed get one later" do
    broadcaster = user_fixture()
    {:ok, gathering} = Gatherings.create_gathering(broadcaster.id, %{"title" => "Old"})
    write_synthetic_segments!(gathering.id, duration_seconds: 2)
    :ok = perform_job(ArchiveGathering, %{"gathering_id" => gathering.id})
    replay = Posts.replay_of(gathering.id)
    Khenes.Repo.update!(Ecto.Changeset.change(replay, waveform: nil))
    {:ok, lost} = Posts.create_audio_post(broadcaster.id, %{}, %{url: "/media/gone.m4a"})

    assert Enum.sort(Posts.draw_missing_waveforms()) ==
             Enum.sort([{replay.id, :ok}, {lost.id, :unreadable}])

    assert [_ | _] = Posts.get_post!(replay.id).waveform
  end

  test "a gathering that never streamed audio archives to :ok with no post" do
    broadcaster = user_fixture()
    {:ok, gathering} = Gatherings.create_gathering(broadcaster.id, %{"title" => "Dead air"})

    assert :ok = perform_job(ArchiveGathering, %{"gathering_id" => gathering.id})
    assert Posts.list_for_user(broadcaster.id) == []
  end
end
