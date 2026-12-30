defmodule Khenes.ListeningTest do
  use Khenes.DataCase, async: true

  import Khenes.AccountsFixtures

  alias Khenes.{Listening, Posts, Repo}
  alias Khenes.Listening.Listen

  defp recording(duration_ms \\ 600_000, title \\ "River") do
    {:ok, post} =
      Posts.create_audio_post(
        user_fixture().id,
        %{"title" => title, "duration_ms" => duration_ms},
        %{url: "/media/#{Ecto.UUID.generate()}.m4a"}
      )

    post
  end

  test "remembers where someone stopped and adds up what they heard" do
    user = user_fixture()
    post = recording()

    assert Listening.position(user.id, post.id) == 0
    assert :ok = Listening.save_progress(user.id, post.id, 20_000, 20_000)
    assert :ok = Listening.save_progress(user.id, post.id, 45_000, 10_000)

    assert Listening.position(user.id, post.id) == 45_000
    assert %{heard_ms: 30_000, finished_at: nil} = Repo.one(Listen)
  end

  test "one report cannot claim more than a minute, nor take time away" do
    user = user_fixture()
    post = recording()

    :ok = Listening.save_progress(user.id, post.id, 1_000, 9_000_000)
    :ok = Listening.save_progress(user.id, post.id, -5, -9_000)

    assert %{heard_ms: 60_000, position_ms: 0} = Repo.one(Listen)
  end

  test "reaching the end finishes it, starts over next time, and stays finished" do
    user = user_fixture()
    post = recording(100_000)

    :ok = Listening.save_progress(user.id, post.id, 95_000, 10_000)
    assert %{position_ms: 0, finished_at: %DateTime{}} = Repo.one(Listen)
    assert Listening.in_progress(user.id) == []

    :ok = Listening.save_progress(user.id, post.id, 30_000, 10_000)
    assert %{position_ms: 30_000, finished_at: %DateTime{}} = Repo.one(Listen)
  end

  test "only recordings can be listened to" do
    user = user_fixture()
    {:ok, tiding} = Posts.create_tiding(user.id, %{"body" => "words"})

    assert :error = Listening.save_progress(user.id, tiding.id, 10_000, 10_000)
    assert :error = Listening.save_progress(user.id, Ecto.UUID.generate(), 10_000, 10_000)
  end

  test "in_progress lists what was started, latest first, without taps" do
    user = user_fixture()
    [older, newer, tapped] = for title <- ~w(older newer tapped), do: recording(600_000, title)

    :ok = Listening.save_progress(user.id, older.id, 30_000, 10_000)
    :ok = Listening.save_progress(user.id, newer.id, 40_000, 10_000)
    :ok = Listening.save_progress(user.id, tapped.id, 2_000, 2_000)

    Repo.update_all(from(l in Listen, where: l.post_id == ^older.id),
      set: [updated_at: DateTime.add(DateTime.utc_now(:second), -60)]
    )

    assert [{%{title: "newer"} = post, 40_000}, {%{title: "older"}, 30_000}] =
             Listening.in_progress(user.id)

    assert post.user.profile.display_name
  end

  test "what is forgotten leaves the list and starts over, but was still heard" do
    user = user_fixture()
    post = recording()
    :ok = Listening.save_progress(user.id, post.id, 30_000, 30_000)

    :ok = Listening.forget(user.id, post.id)
    assert Listening.in_progress(user.id) == []
    assert Listening.position(user.id, post.id) == 0
    assert Listening.counts_for([post.id]) == %{post.id => 1}
  end

  test "counts_for counts people, not visits" do
    [a, b] = [user_fixture(), user_fixture()]
    post = recording()

    for user <- [a, a, b], do: Listening.save_progress(user.id, post.id, 9_000, 9_000)

    assert Listening.counts_for([post.id]) == %{post.id => 2}
  end

  test "listening is announced as telemetry, live rooms too" do
    ref = :telemetry_test.attach_event_handlers(self(), [[:khenes, :listening, :heard]])
    user = user_fixture()

    :ok = Listening.save_progress(user.id, recording().id, 8_000, 8_000)
    :ok = Listening.heard(user.id, 5_000, :room)

    assert_received {_, ^ref, %{milliseconds: 8_000}, %{kind: :recording}}
    assert_received {_, ^ref, %{milliseconds: 5_000}, %{kind: :room}}
  end
end
