defmodule Khenes.EngagementTest do
  use Khenes.DataCase, async: true

  import Khenes.AccountsFixtures

  alias Khenes.{Engagement, Gatherings, Listening, Posts, Repo, Social}

  test "counts listening, people who came back, and what they did" do
    [ada, tunde] = [user_fixture(), user_fixture()]

    {:ok, talk} =
      Posts.create_audio_post(ada.id, %{"title" => "Talk", "duration_ms" => 100_000}, %{
        url: "/media/a.m4a"
      })

    for _ <- 1..2, do: :ok = Listening.save_progress(tunde.id, talk.id, 50_000, 60_000)
    :ok = Listening.save_progress(tunde.id, talk.id, 99_000, 0)
    :ok = Listening.heard(ada.id, 60_000, :room)

    # Tunde also listened yesterday
    Repo.insert_all("listening_days", [
      %{
        user_id: Ecto.UUID.dump!(tunde.id),
        day: Date.add(Date.utc_today(), -1),
        heard_ms: 120_000
      }
    ])

    :ok = Posts.toggle_reaction(tunde.id, talk.id, :heart)
    {:ok, _} = Posts.add_comment(tunde.id, talk.id, "Good")
    {:ok, _} = Social.cling(tunde.id, ada.id)

    {:ok, room} = Gatherings.create_gathering(ada.id, %{"title" => "Evening"})
    :ok = Gatherings.mark_live!(room.id)

    assert %{
             "minutes listened" => 5,
             "people who listened" => 2,
             "came back on another day" => 1,
             "recordings heard to the end" => 1,
             "posts" => 1,
             "reactions" => 1,
             "comments" => 1,
             "new clings" => 1,
             "rooms" => 1,
             "people in rooms" => 0
           } = Map.new(Engagement.summary(7))

    assert Engagement.report(7) =~ ~r/Last 7 days\n\s+5  minutes listened/
  end

  test "an empty week is zeros" do
    assert Enum.all?(Engagement.summary(7), fn {_label, n} -> n == 0 end)
  end
end
