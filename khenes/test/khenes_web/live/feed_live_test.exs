defmodule KhenesWeb.FeedLiveTest do
  use KhenesWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Khenes.AccountsFixtures

  alias Khenes.{Gatherings, Listening, Posts, Profiles, Repo, Social}

  # Someone who clings to an author, and is looking at their feed.
  setup %{conn: conn} do
    [viewer, author] = [user_fixture(), user_fixture()]
    {:ok, _} = Social.cling(viewer.id, author.id)
    %{conn: log_in_user(conn, viewer), viewer: viewer, author: author}
  end

  defp tiding(user, body \\ "Good morning") do
    {:ok, post} = Posts.create_tiding(user.id, %{"body" => body})
    post
  end

  defp recording(user, title \\ "The river") do
    {:ok, post} =
      Posts.create_audio_post(
        user.id,
        %{"title" => title, "duration_ms" => 100_000, "waveform" => [10, 90, 40]},
        %{url: "/uploads/river.m4a", byte_size: 1}
      )

    post
  end

  defp open(conn) do
    {:ok, lv, _html} = live(conn, ~p"/feed")
    lv
  end

  defp count(lv, selector) do
    lv |> render() |> LazyHTML.from_fragment() |> LazyHTML.query(selector) |> Enum.count()
  end

  describe "whose posts" do
    test "the people someone clings to and their own, not strangers", %{conn: conn} = c do
      theirs = tiding(c.author)
      own = tiding(c.viewer)
      stranger = tiding(user_fixture())

      lv = open(conn)
      assert has_element?(lv, "#post-#{theirs.id}")
      assert has_element?(lv, "#post-#{own.id}")
      refute has_element?(lv, "#post-#{stranger.id}")
      refute has_element?(lv, "#everyone")
    end

    test "everyone's, saying so, while one's people are quiet", %{conn: conn} do
      stranger = tiding(user_fixture())
      lv = open(conn)
      assert has_element?(lv, "#post-#{stranger.id}")
      assert has_element?(lv, "#everyone")
    end

    test "a visitor reads along, and is asked to join instead of to write" do
      post = tiding(user_fixture())
      lv = open(build_conn())
      assert has_element?(lv, "#post-#{post.id}")
      assert has_element?(lv, "aside a[href='/users/register']")
      refute has_element?(lv, "#composer")
    end

    test "says so when there is nothing at all", %{conn: conn} do
      assert open(conn) |> element("main .empty") |> render() =~ "Nobody has posted anything yet"
    end
  end

  describe "a list that goes on" do
    test "loads page by page until it has shown everything", %{conn: conn} = c do
      for n <- 1..17, do: tiding(c.author, "Tiding #{n}")
      lv = open(conn)
      assert count(lv, "#posts article") == 15
      refute has_element?(lv, "#caught-up")

      lv |> element("#more") |> render_click()
      assert count(lv, "#posts article") == 17
      refute has_element?(lv, "#more")
      assert has_element?(lv, "#caught-up")
    end

    test "comes back as long as it was, within reason", %{conn: conn} = c do
      for n <- 1..20, do: tiding(c.author, "Tiding #{n}")

      for {before, shown} <- [{18, 18}, {3, 15}, {9_000_000, 20}, {"x", 15}] do
        lv = conn |> put_connect_params(%{"posts" => before}) |> open()
        assert count(lv, "#posts article") == shown
      end
    end
  end

  describe "while someone is reading" do
    test "new posts wait behind a button, one's own do not", %{conn: conn} = c do
      lv = open(conn)
      new = tiding(c.author)
      refute has_element?(lv, "#post-#{new.id}")

      assert lv |> element("#fresh") |> render() =~
               "New from #{Profiles.get_or_create!(c.author).display_name}"

      another = tiding(c.author)
      assert lv |> element("#fresh") |> render() =~ "2 new posts"

      lv |> element("#fresh") |> render_click()
      assert has_element?(lv, "#post-#{new.id}")
      assert has_element?(lv, "#post-#{another.id}")
      refute has_element?(lv, "#fresh")

      own = tiding(c.viewer)
      assert has_element?(lv, "#post-#{own.id}")
      refute has_element?(lv, "#fresh")
    end

    test "a post deleted by its author leaves every open feed", %{conn: conn} = c do
      post = tiding(c.author)
      lv = open(conn)
      {:ok, _} = Posts.delete_post(c.author.id, post.id)
      refute has_element?(lv, "#post-#{post.id}")
      assert has_element?(lv, "main .empty")
    end

    test "a post that is gone again before it could be shown does no harm", %{conn: conn} = c do
      lv = open(conn)

      Phoenix.PubSub.broadcast(
        Khenes.PubSub,
        "feed:#{c.viewer.id}",
        {:new_post, Ecto.UUID.generate()}
      )

      refute has_element?(lv, "#fresh")
    end
  end

  describe "hearts and torches" do
    setup c do
      post = tiding(c.author)
      %{post: post, lv: open(c.conn)}
    end

    test "are given and taken back in place", %{lv: lv, post: post, viewer: viewer} do
      lv |> element("#heart-#{post.id}") |> render_click()
      assert has_element?(lv, "#heart-#{post.id}[aria-pressed=true] [data-count]", "1")
      assert has_element?(lv, "#torch-#{post.id}[aria-pressed=false]")
      assert Posts.reacted?(viewer.id, post.id, :heart)

      lv |> element("#heart-#{post.id}") |> render_click()
      assert has_element?(lv, "#heart-#{post.id}[aria-pressed=false]")
      assert count(lv, "#heart-#{post.id} [data-count]:empty") == 1
    end

    test "from other people change the number, not whose it is", %{lv: lv, post: post} do
      :ok = Posts.toggle_reaction(user_fixture().id, post.id, :torch)
      assert has_element?(settle(lv), "#torch-#{post.id}[aria-pressed=false] [data-count]", "1")
    end

    test "need an account", %{post: post} do
      lv = open(build_conn())

      assert {:error, {:live_redirect, %{to: "/users/log-in"}}} =
               lv |> element("#heart-#{post.id}") |> render_click()
    end
  end

  describe "comments" do
    setup c do
      post = tiding(c.author)
      {:ok, _} = Posts.add_comment(c.author.id, post.id, "The first word")
      %{post: post, lv: open(c.conn)}
    end

    test "open over the feed, take an answer and are counted", %{lv: lv, post: post} = c do
      refute render(lv) =~ "The first word"
      lv |> element("#comment-button-#{post.id}") |> render_click()
      assert has_element?(lv, "#comments [data-comment] .tag", "Author")

      lv |> form("#comment-form-#{post.id}", %{body: "And the second"}) |> render_submit()
      assert has_element?(settle(lv), "#comments [data-comment]", "And the second")
      assert has_element?(lv, "#comment-button-#{post.id} [data-count]", "2")
      assert [%{user_id: id}, _] = Posts.list_comments(post.id)
      assert id == c.viewer.id
    end

    test "from others appear while it is open, and are counted when it is not", c do
      c.lv |> element("#comment-button-#{c.post.id}") |> render_click()
      {:ok, comment} = Posts.add_comment(c.author.id, c.post.id, "Me again")
      assert has_element?(settle(c.lv), "#comments [data-comment]", "Me again")

      {:ok, _} = Posts.delete_comment(c.author.id, comment.id)
      refute has_element?(settle(c.lv), "#comments [data-comment]", "Me again")

      render_hook(c.lv, "close_comments", %{})
      {:ok, _} = Posts.add_comment(c.author.id, c.post.id, "Still here")
      refute render(c.lv) =~ "Still here"
      assert has_element?(settle(c.lv), "#comment-button-#{c.post.id} [data-count]", "2")
    end

    test "a blank one is refused with a reason", %{lv: lv, post: post} do
      lv |> element("#comment-button-#{post.id}") |> render_click()
      lv |> form("#comment-form-#{post.id}", %{body: "   "}) |> render_submit()
      assert has_element?(settle(lv), "#comments [role=alert]")
      assert [_only] = Posts.list_comments(post.id)
    end

    test "a visitor reads them and is asked to log in", %{post: post} do
      lv = open(build_conn())
      lv |> element("#comment-button-#{post.id}") |> render_click()
      assert has_element?(lv, "#comments [data-comment]", "The first word")
      refute has_element?(lv, "#comment-form-#{post.id}")
      assert has_element?(lv, "#comments a[href='/users/log-in']")
    end

    test "only posts on this page can be opened", %{lv: lv} do
      render_hook(lv, "comments", %{"id" => tiding(user_fixture()).id})
      refute has_element?(lv, "#comments form")
    end
  end

  describe "deleting" do
    test "is for one's own posts, after a question", %{conn: conn} = c do
      own = tiding(c.viewer)
      theirs = tiding(c.author)
      lv = open(conn)
      refute has_element?(lv, "#menu-#{theirs.id}")

      lv |> element("#delete-#{own.id}") |> render_click()
      assert has_element?(lv, "#post-#{own.id}")
      lv |> element("#delete-post button", "Delete") |> render_click()
      refute has_element?(lv, "#post-#{own.id}")
      assert Posts.count_for_user(c.viewer.id) == 0
    end

    test "cannot be talked into deleting someone else's", %{conn: conn} = c do
      theirs = tiding(c.author)
      lv = open(conn)
      render_hook(lv, "ask_delete", %{"id" => theirs.id})
      render_hook(lv, "delete_post", %{})
      assert Posts.get_post(theirs.id)
    end
  end

  describe "listening" do
    test "a recording is a card that plays in place", %{conn: conn} = c do
      post = recording(c.author)
      :ok = Listening.save_progress(user_fixture().id, post.id, 8_000, 8_000)
      lv = open(conn)

      assert has_element?(
               lv,
               "#posts[data-playlist] #track-#{post.id}[data-track-id] [data-play]"
             )

      assert has_element?(lv, "#track-#{post.id} .wave[role=slider]")
      assert has_element?(lv, "#track-#{post.id} [data-time]", "1 person listened")
    end

    test "what was started can be picked up again, or put away", %{conn: conn} = c do
      post = recording(c.author)
      :ok = Listening.save_progress(c.viewer.id, post.id, 40_000, 40_000)

      lv = open(conn)
      assert has_element?(lv, "#continue-#{post.id}[data-from='0.4'] [data-time]", "1:00 left")

      lv |> element("#forget-#{post.id}") |> render_click()
      refute has_element?(lv, "#continue")
      assert Listening.in_progress(c.viewer.id) == []
    end
  end

  describe "who is live" do
    test "appears by itself, one's own people first, and goes again", %{conn: conn} = c do
      lv = open(conn)
      refute has_element?(lv, "#on-air")

      {:ok, theirs} = Gatherings.create_gathering(c.author.id, %{"title" => "Evening prayer"})
      Gatherings.mark_live!(theirs.id)
      {:ok, other} = Gatherings.create_gathering(user_fixture().id, %{"title" => "Football"})
      Gatherings.mark_live!(other.id)

      assert has_element?(
               lv,
               "#on-air a:first-child#room-#{theirs.id}[href='/gatherings/#{theirs.id}']"
             )

      assert has_element?(lv, "#on-air #room-#{other.id}")

      Gatherings.mark_ended!(theirs.id)
      refute has_element?(lv, "#room-#{theirs.id}")
    end
  end

  describe "people to cling to" do
    test "are clung to from here, and then the feed can be brought up to date",
         %{conn: conn} = c do
      someone = user_fixture()
      post = tiding(someone)
      tiding(c.author)

      lv = open(conn)
      lv |> element("#people-#{someone.id}-cling") |> render_click()
      assert has_element?(lv, "#people-#{someone.id}-cling[aria-pressed=true]")
      assert Social.clinging?(c.viewer.id, someone.id)
      refute has_element?(lv, "#post-#{post.id}")

      lv |> element("#fresh") |> render_click()
      assert has_element?(lv, "#post-#{post.id}")

      lv |> element("#people-#{someone.id}-cling") |> render_click()
      refute Social.clinging?(c.viewer.id, someone.id)
    end

    test "need an account" do
      someone = user_fixture()
      tiding(someone)
      lv = open(build_conn())

      assert {:error, {:live_redirect, %{to: "/users/log-in"}}} =
               lv |> element("#people-#{someone.id}-cling") |> render_click()
    end
  end

  test "opening the feed asks the database the same number of times for 1 post or 15", c do
    ask = fn ->
      ref = make_ref()
      me = self()

      # Other tests ask the database too, at the same time.
      count = fn _, _, _, _ ->
        if me in [self() | Process.get(:"$callers", [])], do: send(me, ref)
      end

      :telemetry.attach(ref, [:khenes, :repo, :query], count, nil)
      html = c.conn |> get(~p"/feed") |> html_response(200)
      :telemetry.detach(ref)
      {drain(ref, 0), html}
    end

    tiding(c.author)
    {one, _} = ask.()
    for n <- 1..14, do: tiding(c.author, "Tiding #{n}")
    {many, html} = ask.()
    assert html =~ "Tiding 14"
    assert one > 0
    assert many == one
    assert Repo.aggregate(Posts.Post, :count) == 15
  end

  defp drain(ref, n) do
    receive do
      ^ref -> drain(ref, n + 1)
    after
      0 -> n
    end
  end
end
