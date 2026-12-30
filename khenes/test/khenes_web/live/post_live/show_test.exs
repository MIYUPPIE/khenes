defmodule KhenesWeb.PostLive.ShowTest do
  use KhenesWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Khenes.AccountsFixtures

  alias Khenes.{Gatherings, Posts, Profiles, Social, Transcripts}

  setup do
    author = user_fixture()
    {:ok, post} = Posts.create_tiding(author.id, %{"body" => "The Gospel is taking over"})
    %{author: author, post: post}
  end

  defp open(conn, post) do
    {:ok, lv, _html} = live(conn, ~p"/posts/#{post.id}")
    lv
  end

  defp recording(user, attrs \\ %{}) do
    {:ok, post} =
      Posts.create_audio_post(
        user.id,
        Map.merge(%{"title" => "Sounds of mystery", "duration_ms" => 180_000}, attrs),
        %{url: "/uploads/clip.m4a", byte_size: 10}
      )

    post
  end

  describe "what it shows" do
    test "a tiding in full, with links to follow and nothing else to run", c do
      body = "Read https://example.com/a?b=1&c=2. Then <script>alert(1)</script>\nand rest."
      {:ok, post} = Posts.create_tiding(c.author.id, %{"body" => body})
      lv = open(c.conn, post)

      assert has_element?(lv, "article a[href='https://example.com/a?b=1&c=2'][rel~=nofollow]")
      html = lv |> element("article .whitespace-pre-line") |> render()
      assert html =~ "</a>. Then &lt;script&gt;"
    end

    test "every photo, described", %{conn: conn, author: author} do
      {:ok, post} =
        Posts.create_image_post(author.id, %{"title" => "The kiln"}, [
          %{url: "/uploads/a.jpg", byte_size: 1},
          %{url: "/uploads/b.jpg", byte_size: 1}
        ])

      lv = open(conn, post)
      assert has_element?(lv, "img[src='/uploads/a.jpg'][alt='Photo 1 of 2: The kiln']")
      assert has_element?(lv, "img[src='/uploads/b.jpg'][alt='Photo 2 of 2: The kiln']")
    end

    test "a recording to play and move along, with or without its shape", c do
      lv = open(c.conn, recording(c.author, %{"waveform" => [1, 40, 20]}))
      assert has_element?(lv, "#stage[data-stage] .wave[data-scrub]")
      assert has_element?(lv, "#stage [data-rate]")

      lv = open(c.conn, recording(c.author))
      assert has_element?(lv, "#stage .line[data-scrub]")
      assert has_element?(lv, "#stage h1", "Sounds of mystery")
    end

    test "the words of a live room, each line leading to its moment", c do
      {:ok, gathering} = Gatherings.create_gathering(c.author.id, %{"title" => "Evening"})

      Transcripts.replace_final!(gathering.id, [
        %{text: "Welcome", start_ms: 0, end_ms: 900},
        %{text: "Let us begin", start_ms: 1_500, end_ms: 2_500}
      ])

      post = recording(c.author, %{"gathering_id" => gathering.id})
      lv = open(c.conn, post)

      assert has_element?(
               lv,
               "[data-transcript='#{post.id}'] button[data-at='1.5']",
               "Let us begin"
             )

      assert has_element?(lv, "#download-transcript")
    end

    test "what else there is to hear by the same person", %{conn: conn, author: author} do
      other = recording(author, %{"title" => "Another one"})
      lv = open(conn, recording(author))
      assert has_element?(lv, "[data-playlist] #more-#{other.id}", "Another one")
      refute has_element?(open(conn, other), "#more-#{other.id}")
    end

    test "a shared link says what it is", %{conn: conn, post: post, author: author} do
      html = conn |> get(~p"/posts/#{post.id}") |> html_response(200)
      assert html =~ ~s(property="og:title" content="The Gospel is taking over")
      assert html =~ "By #{Profiles.get_or_create!(author).display_name} on Khenes"
      assert html =~ ~r/property="og:image" content="http[^"]+icon-512/
    end

    test "nothing for an id there is not", %{conn: conn} do
      assert_raise Ecto.NoResultsError, fn -> live(conn, ~p"/posts/#{Ecto.UUID.generate()}") end
    end
  end

  describe "hearts and torches" do
    test "ask a visitor to log in", %{conn: conn, post: post} do
      assert {:error, {:live_redirect, %{to: "/users/log-in"}}} =
               conn |> open(post) |> element("#heart-#{post.id}") |> render_click()
    end

    test "are counted apart, and taken back", %{conn: conn, post: post} do
      lv = conn |> log_in_user(user_fixture()) |> open(post)
      lv |> element("#heart-#{post.id}") |> render_click()
      lv |> element("#torch-#{post.id}") |> render_click()
      assert has_element?(lv, "#heart-#{post.id}[aria-pressed=true] [data-count]", "1")
      assert has_element?(lv, "#torch-#{post.id}[aria-pressed=true] [data-count]", "1")

      lv |> element("#heart-#{post.id}") |> render_click()
      assert has_element?(lv, "#heart-#{post.id}[aria-pressed=false]")
      assert Posts.reaction_counts(post.id) == %{heart: 0, torch: 1}
    end

    test "from someone else arrive by themselves", %{conn: conn, post: post} do
      lv = open(conn, post)
      :ok = Posts.toggle_reaction(user_fixture().id, post.id, :torch)
      assert has_element?(settle(lv), "#torch-#{post.id}[aria-pressed=false] [data-count]", "1")
    end
  end

  describe "the conversation" do
    test "takes an answer, latest first, and marks the author", %{conn: conn, post: post} = c do
      {:ok, _} = Posts.add_comment(c.author.id, post.id, "What do you think?")
      lv = conn |> log_in_user(user_fixture()) |> open(post)
      assert has_element?(lv, "#comments [data-comment] .tag", "Author")

      lv |> form("#comment-form-#{post.id}", %{body: "God is good"}) |> render_submit()
      form = "comment-form-#{post.id}"
      assert_push_event(lv, "reset", %{id: ^form})
      assert has_element?(settle(lv), "#comments [data-comment]:first-of-type", "God is good")
      assert has_element?(lv, "#comment-button-#{post.id} [data-count]", "2")
    end

    test "grows while someone is reading, and shrinks", %{conn: conn, post: post} do
      lv = open(conn, post)
      assert has_element?(lv, "#comments", "Nobody has said anything yet")
      commenter = user_fixture()
      {:ok, comment} = Posts.add_comment(commenter.id, post.id, "arrived on its own")
      assert has_element?(settle(lv), "#comments [data-comment]", "arrived on its own")
      {:ok, _} = Posts.delete_comment(commenter.id, comment.id)
      refute has_element?(settle(lv), "#comments [data-comment]")
    end

    test "starts with the latest twenty; the ones before are a press away", c do
      for n <- 1..23, do: {:ok, _} = Posts.add_comment(c.author.id, c.post.id, "Comment #{n}.")
      lv = open(c.conn, c.post)

      count = fn ->
        lv
        |> render()
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("[data-comment]")
        |> Enum.count()
      end

      assert count.() == 20
      lv |> element("#comments button", "Earlier comments") |> render_click()
      assert count.() == 23
      refute has_element?(lv, "#comments button", "Earlier comments")
    end

    test "one's own comment can be deleted, by oneself and by the author of the post", c do
      [writer, other] = [user_fixture(), user_fixture()]
      {:ok, comment} = Posts.add_comment(writer.id, c.post.id, "Hm")
      refute c.conn |> log_in_user(other) |> open(c.post) |> has_element?("#delete-#{comment.id}")

      assert c.conn
             |> log_in_user(writer)
             |> open(c.post)
             |> has_element?("#delete-#{comment.id}")

      lv = c.conn |> log_in_user(c.author) |> open(c.post)
      lv |> element("#delete-#{comment.id}") |> render_click()
      refute has_element?(settle(lv), "#comments [data-comment]")
      assert Posts.list_comments(c.post.id) == []
    end

    test "a visitor can read it and is asked to log in to join", %{conn: conn, post: post} do
      lv = open(conn, post)
      refute has_element?(lv, "#comment-form-#{post.id}")
      assert has_element?(lv, "#comments a[href='/users/log-in']")

      assert_raise ArgumentError, fn ->
        lv |> form("#comment-form-#{post.id}") |> render_submit()
      end
    end
  end

  test "its author can be clung to from here", %{conn: conn, post: post, author: author} do
    reader = user_fixture()
    lv = conn |> log_in_user(reader) |> open(post)
    lv |> element("#cling-author") |> render_click()
    assert has_element?(lv, "#cling-author[aria-pressed=true]")
    assert Social.clinging?(reader.id, author.id)
  end

  describe "deleting" do
    test "asks first, and leads back to the feed", %{conn: conn, post: post, author: author} do
      lv = conn |> log_in_user(author) |> open(post)
      refute has_element?(lv, "#cling-author")
      lv |> element("#delete-post button", "Delete") |> render_click()
      assert_redirect(lv, ~p"/feed")
      refute Posts.get_post(post.id)
    end

    test "takes along whoever is reading it", %{conn: conn, post: post, author: author} do
      lv = open(conn, post)
      refute has_element?(lv, "#delete")
      {:ok, _} = Posts.delete_post(author.id, post.id)
      assert %{"info" => "That post was deleted."} = assert_redirect(lv, ~p"/feed")
    end
  end
end
