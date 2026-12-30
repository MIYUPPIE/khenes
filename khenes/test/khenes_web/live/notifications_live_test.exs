defmodule KhenesWeb.NotificationsLiveTest do
  use KhenesWeb.ConnCase, async: true

  import Ecto.Query, only: [from: 2]
  import Phoenix.LiveViewTest
  import Khenes.AccountsFixtures

  alias Khenes.{Notifications, Posts, Profiles, Repo, Social}
  alias Khenes.Notifications.Notification

  setup %{conn: conn} do
    [alice, bob] = [user_fixture(), user_fixture()]
    {:ok, post} = Posts.create_tiding(alice.id, %{"body" => "Hello everyone"})
    %{conn: log_in_user(conn, alice), alice: alice, bob: bob, post: post}
  end

  defp open(conn) do
    {:ok, lv, _html} = live(conn, ~p"/notifications")
    lv
  end

  defp name(user), do: Profiles.get_or_create!(user).display_name

  defp texts(lv, selector) do
    lv
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query(selector)
    |> Enum.map(&(&1 |> LazyHTML.text() |> String.split() |> Enum.join(" ")))
  end

  test "needs an account" do
    assert {:error, {:redirect, %{to: "/users/log-in"}}} = live(build_conn(), ~p"/notifications")
  end

  test "says what will appear while there is nothing", %{conn: conn} do
    lv = open(conn)
    assert has_element?(lv, "main", "Nothing yet.")
    refute has_element?(lv, "main .row")
  end

  test "says who did what, and leads there", %{conn: conn, bob: bob, post: post, alice: alice} do
    {:ok, _} = Social.cling(bob.id, alice.id)
    {:ok, _} = Posts.add_comment(bob.id, post.id, "Amen!")
    :ok = Posts.toggle_reaction(bob.id, post.id, :torch)

    lv = open(conn)

    for {what, path} <- [
          {"clings to you now", ~p"/profile/#{bob.id}"},
          {"commented on your post", ~p"/posts/#{post.id}"},
          {"gave your post a torch", ~p"/posts/#{post.id}"}
        ],
        do: assert(has_element?(lv, ".row a[href='#{path}']", "#{name(bob)} #{what}"))

    assert has_element?(lv, ".row", "Hello everyone")
  end

  test "the same thing done by several people is one line", %{conn: conn, post: post} do
    people = for _ <- 1..4, do: user_fixture()
    for person <- people, do: :ok = Posts.toggle_reaction(person.id, post.id, :heart)
    [_, _, third, fourth] = people

    lv = open(conn)
    assert [line] = texts(lv, "main .row")
    assert line =~ "#{name(fourth)}, #{name(third)} and 2 others hearted your post"
  end

  test "are under the day they happened", %{conn: conn, alice: alice} do
    for days <- [0, 1, 3, 30] do
      {:ok, n} = Notifications.notify(alice.id, user_fixture().id, :cling)
      at = DateTime.add(DateTime.utc_now(), -days, :day)
      Repo.update_all(from(x in Notification, where: x.id == ^n.id), set: [inserted_at: at])
    end

    assert conn |> open() |> texts("main section h2.label") ==
             ["Today", "Yesterday", "This week", "Earlier"]
  end

  describe "what is new" do
    test "is read by opening the page, and stays marked while it is open", c do
      {:ok, _} = Social.cling(c.bob.id, c.alice.id)
      # Loading the page without connecting reads nothing.
      c.conn |> get(~p"/notifications") |> html_response(200)
      assert Notifications.unread_count(c.alice.id) == 1

      lv = open(c.conn)
      assert Notifications.unread_count(c.alice.id) == 0
      assert has_element?(lv, ".row[data-new]", name(c.bob))

      # Something else arrives: it goes on top, and the first keeps its mark.
      {:ok, _} = Posts.add_comment(c.bob.id, c.post.id, "Amen!")
      assert [newest, first] = texts(lv, ".row[data-new]")
      assert newest =~ "commented"
      assert first =~ "clings to you"
      assert Notifications.unread_count(c.alice.id) == 0

      refute c.conn |> open() |> has_element?(".row[data-new]")
    end
  end

  test "a cling can be answered with one", %{conn: conn, alice: alice, bob: bob} do
    {:ok, _} = Social.cling(bob.id, alice.id)
    lv = open(conn)

    lv |> element("#cling-#{bob.id}[aria-pressed=false]") |> render_click()
    assert has_element?(lv, "#cling-#{bob.id}[aria-pressed=true]")
    assert Social.clinging?(alice.id, bob.id)
    assert conn |> open() |> has_element?("#cling-#{bob.id}[aria-pressed=true]")
  end

  # The number itself is the dock's to draw (see dock_live_test.exs), so that it
  # stays right while pages change.
  test "every page has a way in, with room for the count", %{conn: conn} do
    {:ok, lv, _html} = live(conn, ~p"/feed")
    assert has_element?(lv, "header a[href='/notifications'] .unread")
    assert has_element?(lv, "a.tabbar-link[href='/notifications'] .unread")
  end
end
