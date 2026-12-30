defmodule KhenesWeb.DockLiveTest do
  use KhenesWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Khenes.AccountsFixtures

  alias Khenes.{Gatherings, Listening, Notifications, Posts, Rooms, Social}
  alias KhenesWeb.DockLive

  setup %{conn: conn} do
    user = user_fixture()
    host = user_fixture()
    {:ok, room} = Gatherings.create_gathering(host.id, %{"title" => "Sunday service"})
    :ok = Gatherings.mark_live!(room.id)
    %{user: user, host: host, room: room, guest: conn, conn: log_in_user(conn, user)}
  end

  defp dock(conn) do
    session = conn |> get(~p"/feed") |> get_session()
    {:ok, dock, _html} = live_isolated(conn, DockLive, session: session)
    dock
  end

  test "is on every page, outside of it, so that it outlives it", %{guest: guest} do
    html = guest |> get(~p"/feed") |> html_response(200)
    assert html =~ ~s(id="dock-controls")
    [_page, after_page] = String.split(html, "</main>", parts: 2)
    assert after_page =~ ~s(id="dock-controls")
  end

  describe "unread notifications" do
    test "count up with a message about who did what", context do
      %{conn: conn, user: user, host: host} = context
      {:ok, _} = Social.cling(host.id, user.id)
      dock = dock(conn)
      assert has_element?(dock, "#dock-controls[data-unread='1']")

      {:ok, post} = Posts.create_tiding(user.id, %{"body" => "Hello"})
      {:ok, _} = Posts.add_comment(host.id, post.id, "Well said")
      path = "/posts/#{post.id}"
      assert_push_event(dock, "unread", %{count: 2})
      assert_push_event(dock, "toast", %{text: "commented on your post", href: ^path})
    end

    test "go back to nothing once they are read", %{conn: conn, user: user, host: host} do
      {:ok, _} = Social.cling(host.id, user.id)
      dock = dock(conn)
      Notifications.mark_all_read(user.id)
      assert_push_event(dock, "unread", %{count: 0})
    end

    test "someone going live comes with a way in, and is said once", context do
      %{conn: conn, user: user, room: room} = context
      dock = dock(conn)

      Phoenix.PubSub.broadcast(
        Khenes.PubSub,
        "user:#{user.id}:notifications",
        {:gathering_live_notification, room.id, "Ada Obi", "Sunday service"}
      )

      path = "/gatherings/#{room.id}"

      assert_push_event(dock, "toast", %{
        who: "Ada Obi",
        text: "is live: Sunday service",
        href: ^path,
        action: "Join"
      })
    end
  end

  describe "the room this browser is in" do
    test "hearing one from another page counts as being there", %{conn: conn, room: room} do
      dock = dock(conn)
      render_hook(dock, "room", %{"id" => room.id})
      assert_push_event(dock, "listeners", %{count: 1})
      assert Rooms.snapshot(room.id).count == 1

      render_hook(dock, "room", %{"id" => nil})
      assert Rooms.snapshot(room.id).count == 0
    end

    test "a host is not their own listener", %{guest: guest, host: host, room: room} do
      dock = guest |> log_in_user(host) |> dock()
      render_hook(dock, "room", %{"id" => room.id})
      assert_push_event(dock, "listeners", %{count: 0})
      assert Rooms.snapshot(room.id).count == 0
    end

    test "is told when it ends, once", %{guest: guest, room: room} do
      dock = dock(guest)
      render_hook(dock, "room", %{"id" => room.id})
      message = {:gathering_ended, room.id}
      Phoenix.PubSub.broadcast(Khenes.PubSub, "gathering:#{room.id}", message)
      id = room.id
      assert_push_event(dock, "room_over", %{id: ^id, title: "Sunday service"})
      Phoenix.PubSub.broadcast(Khenes.PubSub, "gathering:#{room.id}", message)
      render(dock)
      refute_push_event(dock, "room_over", %{id: ^id}, 20)
    end

    test "that ended while they were offline is told on coming back", %{guest: guest, room: room} do
      :ok = Gatherings.mark_ended!(room.id)
      dock = dock(guest)
      render_hook(dock, "room", %{"id" => room.id})
      id = room.id
      assert_push_event(dock, "room_over", %{id: ^id, title: "Sunday service"})
      assert Rooms.peek(room.id).count == 0
    end

    test "one that does not exist is no room", %{conn: conn} do
      dock = dock(conn)
      render_hook(dock, "room", %{"id" => Ecto.UUID.generate()})
      render_hook(dock, "room", %{"id" => "../etc"})
      assert has_element?(dock, "#dock-controls")
    end
  end

  describe "listening" do
    setup %{host: host} do
      {:ok, post} =
        Posts.create_audio_post(
          host.id,
          %{"title" => "Night vigil", "duration_ms" => 600_000},
          %{url: "/media/a.m4a", byte_size: 1}
        )

      %{post: post}
    end

    test "where someone stopped is kept, and known on their next device", context do
      %{conn: conn, user: user, post: post} = context
      dock = dock(conn)
      render_hook(dock, "progress", %{"id" => post.id, "at_ms" => 125_000, "ms" => 10_000})
      assert Listening.positions(user.id) == %{post.id => 125_000}

      again = dock(conn)
      id = post.id
      assert_push_event(again, "left_at", %{positions: %{^id => 125.0}})
    end

    test "nothing is kept about someone without an account", %{guest: guest, post: post} do
      dock = dock(guest)
      render_hook(dock, "progress", %{"id" => post.id, "at_ms" => 125_000, "ms" => 10_000})
      assert Khenes.Repo.aggregate(Khenes.Listening.Listen, :count) == 0
    end
  end
end
