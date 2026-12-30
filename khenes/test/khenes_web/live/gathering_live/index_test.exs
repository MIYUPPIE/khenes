defmodule KhenesWeb.GatheringLive.IndexTest do
  use KhenesWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Khenes.AccountsFixtures

  alias Khenes.{Gatherings, Posts, Rooms}

  setup do
    {:ok, room} = Gatherings.create_gathering(user_fixture().id, %{"title" => "Evening prayer"})
    %{room: room}
  end

  defp open(conn) do
    {:ok, lv, _html} = live(conn, ~p"/gatherings")
    lv
  end

  test "a room appears when it opens, follows its name, and goes when it ends", c do
    lv = open(c.conn)
    refute has_element?(lv, "#rooms")
    assert has_element?(lv, "main", "No one is live right now")
    assert has_element?(lv, "main a[href='/gatherings/new']")

    :ok = Gatherings.mark_live!(c.room.id)

    assert has_element?(
             lv,
             "#room-#{c.room.id}[href='/gatherings/#{c.room.id}']",
             "Evening prayer"
           )

    {:ok, _} = Gatherings.rename(c.room, "Night vigil")
    assert has_element?(lv, "#room-#{c.room.id}", "Night vigil")

    :ok = Gatherings.mark_ended!(c.room.id)
    refute has_element?(lv, "#room-#{c.room.id}")
  end

  test "how many are listening is counted again while the page is open", c do
    :ok = Gatherings.mark_live!(c.room.id)
    lv = open(c.conn)
    refute has_element?(lv, "#room-#{c.room.id} [data-count]")

    Rooms.join(c.room.id, %{key: "a", user_id: nil, name: "Listener", avatar_url: nil})
    send(lv.pid, :count_rooms)
    assert has_element?(lv, "#room-#{c.room.id} [data-count]", "1")
  end

  test "recordings of earlier rooms are there to hear", %{conn: conn, room: room} do
    refute conn |> open() |> has_element?("#replays")

    {:ok, replay} =
      Posts.create_audio_post(
        room.user_id,
        %{"title" => "Evening prayer", "duration_ms" => 60_000, "gathering_id" => room.id},
        %{url: "/media/a.m4a"}
      )

    assert conn |> open() |> has_element?("#replays #replay-#{replay.id}[data-track]")
  end
end
