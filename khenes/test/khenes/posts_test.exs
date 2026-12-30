defmodule Khenes.PostsTest do
  use Khenes.DataCase, async: true

  import Khenes.AccountsFixtures

  alias Khenes.{Notifications, Posts, Repo, Social}

  describe "create_tiding/2" do
    test "creates a tiding post and fans out to clingers" do
      author = user_fixture()
      follower = user_fixture()
      {:ok, _} = Social.cling(follower.id, author.id)

      Phoenix.PubSub.subscribe(Khenes.PubSub, "feed:#{follower.id}")

      assert {:ok, post} = Posts.create_tiding(author.id, %{"body" => "Gospel on the radio"})
      assert post.kind == :tiding
      assert post.body == "Gospel on the radio"

      assert_receive {:new_post, post_id}
      assert post_id == post.id
    end

    test "requires a body" do
      author = user_fixture()
      assert {:error, changeset} = Posts.create_tiding(author.id, %{"body" => ""})
      assert %{body: ["can't be blank"]} = errors_on(changeset)
    end

    test "also fans out to the author's own feed, so a new post appears live without a reload" do
      author = user_fixture()
      Phoenix.PubSub.subscribe(Khenes.PubSub, "feed:#{author.id}")

      assert {:ok, post} = Posts.create_tiding(author.id, %{"body" => "talking to myself"})

      assert_receive {:new_post, post_id}
      assert post_id == post.id
    end

    test "does not broadcast to people who don't cling to the author" do
      author = user_fixture()
      stranger = user_fixture()

      Phoenix.PubSub.subscribe(Khenes.PubSub, "feed:#{stranger.id}")
      {:ok, _post} = Posts.create_tiding(author.id, %{"body" => "hello"})

      refute_receive {:new_post, _}, 50
    end
  end

  describe "create_image_post/3" do
    test "creates a post with ordered media rows" do
      author = user_fixture()

      images = [
        %{url: "/uploads/a.jpg", byte_size: 100},
        %{url: "/uploads/b.jpg", byte_size: 200}
      ]

      assert {:ok, post} = Posts.create_image_post(author.id, %{"title" => "A day out"}, images)
      assert post.kind == :image_set
      assert post.title == "A day out"

      post = Posts.get_post!(post.id)
      assert Enum.map(post.media, & &1.url) == ["/uploads/a.jpg", "/uploads/b.jpg"]
      assert Enum.map(post.media, & &1.position) == [0, 1]
      assert Enum.all?(post.media, &(&1.kind == :image))
    end
  end

  describe "create_audio_post/3" do
    test "creates a post with one audio media row" do
      author = user_fixture()

      assert {:ok, post} =
               Posts.create_audio_post(
                 author.id,
                 %{
                   "title" => "Sounds of mystery",
                   "duration_ms" => 180_000,
                   "waveform" => [1, 5, 3]
                 },
                 %{url: "/uploads/clip.m4a", byte_size: 4096}
               )

      post = Posts.get_post!(post.id)
      assert post.kind == :audio
      assert post.duration_ms == 180_000
      assert [media] = post.media
      assert media.kind == :audio
      assert media.url == "/uploads/clip.m4a"
    end
  end

  describe "count_for_user/1" do
    test "counts only that user's own posts" do
      alice = user_fixture()
      bob = user_fixture()
      {:ok, _} = Posts.create_tiding(alice.id, %{"body" => "one"})
      {:ok, _} = Posts.create_tiding(alice.id, %{"body" => "two"})
      {:ok, _} = Posts.create_tiding(bob.id, %{"body" => "not alice's"})

      assert Posts.count_for_user(alice.id) == 2
      assert Posts.count_for_user(bob.id) == 1
    end
  end

  describe "list_for_user/1 and list_feed_for/1" do
    test "list_for_user returns only that user's posts, newest first" do
      alice = user_fixture()
      bob = user_fixture()
      {:ok, older} = Posts.create_tiding(alice.id, %{"body" => "first"})
      # utc_datetime (second precision) + a non-monotonic UUID tie-break
      # means the ordering test needs a real second between inserts.
      Process.sleep(1100)
      {:ok, newer} = Posts.create_tiding(alice.id, %{"body" => "second"})
      {:ok, _bobs} = Posts.create_tiding(bob.id, %{"body" => "not alice's"})

      assert Enum.map(Posts.list_for_user(alice.id), & &1.id) == [newer.id, older.id]
    end

    test "list_feed_for returns posts only from people the viewer clings to, not strangers" do
      viewer = user_fixture()
      clinged = user_fixture()
      stranger = user_fixture()
      {:ok, _} = Social.cling(viewer.id, clinged.id)

      {:ok, post} = Posts.create_tiding(clinged.id, %{"body" => "from clinged"})
      {:ok, _} = Posts.create_tiding(stranger.id, %{"body" => "from stranger"})

      ids = Posts.list_feed_for(viewer.id) |> Enum.map(& &1.id)
      assert ids == [post.id]
    end

    test "list_feed_for includes the viewer's own posts alongside people they cling to" do
      viewer = user_fixture()
      clinged = user_fixture()
      stranger = user_fixture()
      {:ok, _} = Social.cling(viewer.id, clinged.id)

      {:ok, own_post} = Posts.create_tiding(viewer.id, %{"body" => "my own tiding"})
      {:ok, clinged_post} = Posts.create_tiding(clinged.id, %{"body" => "from clinged"})
      {:ok, _} = Posts.create_tiding(stranger.id, %{"body" => "from stranger"})

      ids = Posts.list_feed_for(viewer.id) |> Enum.map(& &1.id)
      assert Enum.sort(ids) == Enum.sort([own_post.id, clinged_post.id])
    end

    test "list_feed_for shows the viewer's own posts even when they cling to no one" do
      viewer = user_fixture()
      {:ok, post} = Posts.create_tiding(viewer.id, %{"body" => "just me"})

      assert [only] = Posts.list_feed_for(viewer.id)
      assert only.id == post.id
    end

    test "list_feed_for falls back to recent platform-wide posts when the viewer has neither clings nor posts of their own" do
      viewer = user_fixture()
      stranger = user_fixture()
      {:ok, post} = Posts.create_tiding(stranger.id, %{"body" => "discover me"})

      assert [only] = Posts.list_feed_for(viewer.id)
      assert only.id == post.id
    end
  end

  describe "reactions" do
    test "toggle_reaction adds then removes, updating counts" do
      author = user_fixture()
      reactor = user_fixture()
      {:ok, post} = Posts.create_tiding(author.id, %{"body" => "react to me"})

      assert Posts.reaction_counts(post.id) == %{heart: 0, torch: 0}
      refute Posts.reacted?(reactor.id, post.id, :heart)

      :ok = Posts.toggle_reaction(reactor.id, post.id, :heart)
      assert Posts.reaction_counts(post.id) == %{heart: 1, torch: 0}
      assert Posts.reacted?(reactor.id, post.id, :heart)

      :ok = Posts.toggle_reaction(reactor.id, post.id, :heart)
      assert Posts.reaction_counts(post.id) == %{heart: 0, torch: 0}
      refute Posts.reacted?(reactor.id, post.id, :heart)
    end

    test "heart and torch are independent reactions on the same post" do
      author = user_fixture()
      reactor = user_fixture()
      {:ok, post} = Posts.create_tiding(author.id, %{"body" => "react to me"})

      :ok = Posts.toggle_reaction(reactor.id, post.id, :heart)
      :ok = Posts.toggle_reaction(reactor.id, post.id, :torch)

      assert Posts.reaction_counts(post.id) == %{heart: 1, torch: 1}
    end

    test "toggle_reaction broadcasts on the post's topic" do
      author = user_fixture()
      reactor = user_fixture()
      {:ok, post} = Posts.create_tiding(author.id, %{"body" => "react to me"})

      Phoenix.PubSub.subscribe(Khenes.PubSub, "post:#{post.id}")
      :ok = Posts.toggle_reaction(reactor.id, post.id, :heart)

      assert_receive {:post_engagement, post_id, counts}
      assert post_id == post.id
      assert counts == %{heart_count: 1, torch_count: 0, comment_count: 0}
    end

    test "reaction_summary_for/2 batches counts and the viewer's own reactions for many posts" do
      author = user_fixture()
      viewer = user_fixture()
      other = user_fixture()
      {:ok, hearted_post} = Posts.create_tiding(author.id, %{"body" => "one"})
      {:ok, untouched_post} = Posts.create_tiding(author.id, %{"body" => "two"})

      :ok = Posts.toggle_reaction(viewer.id, hearted_post.id, :heart)
      :ok = Posts.toggle_reaction(other.id, hearted_post.id, :heart)
      :ok = Posts.toggle_reaction(other.id, hearted_post.id, :torch)

      summary =
        Posts.reaction_summary_for([hearted_post.id, untouched_post.id], viewer.id)

      assert summary[hearted_post.id] == %{
               heart_count: 2,
               torch_count: 1,
               hearted?: true,
               torched?: false
             }

      assert summary[untouched_post.id] == %{
               heart_count: 0,
               torch_count: 0,
               hearted?: false,
               torched?: false
             }
    end

    test "reaction_summary_for/2 marks nothing as the viewer's own when viewer_id is nil" do
      author = user_fixture()
      other = user_fixture()
      {:ok, post} = Posts.create_tiding(author.id, %{"body" => "anon viewer"})
      :ok = Posts.toggle_reaction(other.id, post.id, :heart)

      summary = Posts.reaction_summary_for([post.id], nil)

      assert summary[post.id] == %{
               heart_count: 1,
               torch_count: 0,
               hearted?: false,
               torched?: false
             }
    end

    test "toggle_reaction notifies the post's author when a reaction is added" do
      author = user_fixture()
      reactor = user_fixture()
      {:ok, post} = Posts.create_tiding(author.id, %{"body" => "react to me"})

      :ok = Posts.toggle_reaction(reactor.id, post.id, :torch)

      assert [notification] = Notifications.list_for_user(author.id)
      assert notification.type == :reaction
      assert notification.reaction_kind == :torch
      assert notification.actor_id == reactor.id
      assert notification.post_id == post.id
    end

    test "taking a reaction back takes its notification back" do
      author = user_fixture()
      reactor = user_fixture()
      {:ok, post} = Posts.create_tiding(author.id, %{"body" => "react to me"})

      :ok = Posts.toggle_reaction(reactor.id, post.id, :torch)
      :ok = Posts.toggle_reaction(reactor.id, post.id, :heart)
      :ok = Posts.toggle_reaction(reactor.id, post.id, :heart)

      assert [%{reaction_kind: :torch}] = Notifications.list_for_user(author.id)
    end

    test "reacting to your own post does not notify you" do
      author = user_fixture()
      {:ok, post} = Posts.create_tiding(author.id, %{"body" => "my own post"})

      :ok = Posts.toggle_reaction(author.id, post.id, :heart)

      assert Notifications.list_for_user(author.id) == []
    end
  end

  describe "comments" do
    test "add_comment and list_comments" do
      author = user_fixture()
      commenter = user_fixture()
      {:ok, post} = Posts.create_tiding(author.id, %{"body" => "comment on me"})

      assert {:ok, _comment} = Posts.add_comment(commenter.id, post.id, "Amen!")
      assert [comment] = Posts.list_comments(post.id)
      assert comment.body == "Amen!"
    end

    test "add_comment broadcasts on the post's topic" do
      author = user_fixture()
      commenter = user_fixture()
      {:ok, post} = Posts.create_tiding(author.id, %{"body" => "comment on me"})

      Phoenix.PubSub.subscribe(Khenes.PubSub, "post:#{post.id}")
      assert {:ok, _comment} = Posts.add_comment(commenter.id, post.id, "Amen!")

      assert_receive {:comment_added, comment}
      assert comment.post_id == post.id
      assert comment.user.profile.display_name
      assert_receive {:post_engagement, _, %{comment_count: 1}}
    end

    test "come latest first, in the order they were written, a page at a time" do
      [author, reader] = [user_fixture(), user_fixture()]
      {:ok, post} = Posts.create_tiding(author.id, %{"body" => "Talk to me"})

      for n <- 1..6,
          do:
            {:ok, _} = Posts.add_comment(Enum.at([author, reader], rem(n, 2)).id, post.id, "#{n}")

      page = Posts.list_comments(post.id, limit: 4)
      assert Enum.map(page, & &1.body) == ~w(6 5 4 3)

      assert Enum.map(Posts.list_comments(post.id, limit: 4, after: List.last(page)), & &1.body) ==
               ~w(2 1)
    end

    test "can be taken away by who wrote them and by the author of the post" do
      [author, writer, other] = [user_fixture(), user_fixture(), user_fixture()]
      {:ok, post} = Posts.create_tiding(author.id, %{"body" => "Talk to me"})
      {:ok, first} = Posts.add_comment(writer.id, post.id, "First")
      {:ok, second} = Posts.add_comment(writer.id, post.id, "Second")
      Phoenix.PubSub.subscribe(Khenes.PubSub, "post:#{post.id}")

      assert {:error, :not_found} = Posts.delete_comment(other.id, first.id)
      assert {:ok, _} = Posts.delete_comment(writer.id, first.id)
      assert_receive {:comment_deleted, %{body: "First"}}
      assert_receive {:post_engagement, _, %{comment_count: 1}}

      assert {:ok, _} = Posts.delete_comment(author.id, second.id)
      assert {:error, :not_found} = Posts.delete_comment(author.id, second.id)
      assert Posts.list_comments(post.id) == []
    end

    test "comment_count/1 counts comments on a single post" do
      author = user_fixture()
      commenter = user_fixture()
      {:ok, post} = Posts.create_tiding(author.id, %{"body" => "comment on me"})

      assert Posts.comment_count(post.id) == 0
      {:ok, _} = Posts.add_comment(commenter.id, post.id, "one")
      {:ok, _} = Posts.add_comment(commenter.id, post.id, "two")
      assert Posts.comment_count(post.id) == 2
    end

    test "comment_counts_for/1 batches counts for many posts in one query" do
      author = user_fixture()
      commenter = user_fixture()
      {:ok, commented_post} = Posts.create_tiding(author.id, %{"body" => "one"})
      {:ok, untouched_post} = Posts.create_tiding(author.id, %{"body" => "two"})

      {:ok, _} = Posts.add_comment(commenter.id, commented_post.id, "Amen!")
      {:ok, _} = Posts.add_comment(commenter.id, commented_post.id, "Preach!")

      counts = Posts.comment_counts_for([commented_post.id, untouched_post.id])

      assert counts[commented_post.id] == 2
      assert counts[untouched_post.id] == 0
    end

    test "add_comment notifies the post's author" do
      author = user_fixture()
      commenter = user_fixture()
      {:ok, post} = Posts.create_tiding(author.id, %{"body" => "comment on me"})

      {:ok, _comment} = Posts.add_comment(commenter.id, post.id, "Amen!")

      assert [notification] = Notifications.list_for_user(author.id)
      assert notification.type == :comment
      assert notification.actor_id == commenter.id
      assert notification.post_id == post.id
    end

    test "commenting on your own post does not notify you" do
      author = user_fixture()
      {:ok, post} = Posts.create_tiding(author.id, %{"body" => "my own post"})

      {:ok, _comment} = Posts.add_comment(author.id, post.id, "talking to myself")

      assert Notifications.list_for_user(author.id) == []
    end
  end

  describe "list_feed/2" do
    test "pages through posts without repeats, even when they share a second" do
      user = user_fixture()

      written =
        for n <- 1..7 do
          {:ok, post} = Posts.create_tiding(user.id, %{"body" => "Tiding #{n}"})
          post.id
        end

      Repo.update_all(Posts.Post, set: [inserted_at: DateTime.utc_now()])
      source = Posts.feed_source(user.id)
      assert source == {:people, [user.id]}

      first = Posts.list_feed(source, limit: 3)
      # someone posts while you are reading: the next page does not shift
      {:ok, late} = Posts.create_tiding(user.id, %{"body" => "Late"})
      second = Posts.list_feed(source, limit: 3, after: List.last(first))
      third = Posts.list_feed(source, limit: 3, after: List.last(second))

      seen = Enum.map(first ++ second ++ third, & &1.id) -- [late.id]
      assert Enum.sort(seen) == Enum.sort(written)
      assert Posts.list_feed(source, limit: 3, after: List.last(third)) == []
    end

    test "a visitor and someone with a quiet circle see everyone" do
      {:ok, _} = Posts.create_tiding(user_fixture().id, %{"body" => "Hello"})
      assert Posts.feed_source(nil) == :everyone
      assert Posts.feed_source(user_fixture().id) == :everyone
      assert [%{body: "Hello"}] = Posts.list_feed(:everyone)
    end
  end

  describe "narrower lists" do
    test "list_feed can keep to one kind" do
      user = user_fixture()
      {:ok, _} = Posts.create_tiding(user.id, %{"body" => "Words"})
      {:ok, sound} = Posts.create_audio_post(user.id, %{"title" => "Sound"}, %{url: "/a"})

      assert [%{id: id}] = Posts.list_feed({:people, [user.id]}, kind: :audio)
      assert id == sound.id
      assert length(Posts.list_feed({:people, [user.id]}, kind: nil)) == 2
    end

    test "recent_replays are recordings of rooms, not every recording" do
      user = user_fixture()
      {:ok, room} = Khenes.Gatherings.create_gathering(user.id, %{"title" => "Vigil"})
      {:ok, _} = Posts.create_audio_post(user.id, %{"title" => "At home"}, %{url: "/a"})

      {:ok, replay} =
        Posts.create_audio_post(user.id, %{"title" => "Vigil"}, %{url: "/b"})

      Repo.update_all(from(p in Posts.Post, where: p.id == ^replay.id),
        set: [gathering_id: room.id]
      )

      assert [%{title: "Vigil", user: %{profile: %{display_name: _}}}] = Posts.recent_replays()
    end

    test "get_post is nil for a post that is gone" do
      assert Posts.get_post(Ecto.UUID.generate()) == nil
    end
  end

  describe "engagement_for/2" do
    test "adds the comment count to the reactions" do
      [author, reader] = [user_fixture(), user_fixture()]
      {:ok, post} = Posts.create_tiding(author.id, %{"body" => "Hello"})
      {:ok, _} = Posts.add_comment(reader.id, post.id, "Hi")
      :ok = Posts.toggle_reaction(reader.id, post.id, :torch)

      assert Posts.engagement_for([post.id], reader.id)[post.id] == %{
               heart_count: 0,
               torch_count: 1,
               hearted?: false,
               torched?: true,
               comment_count: 1,
               listener_count: 0
             }
    end

    test "counts who listened to a recording" do
      {:ok, post} =
        Posts.create_audio_post(
          user_fixture().id,
          %{"title" => "River", "duration_ms" => 60_000},
          %{url: "/a"}
        )

      for _ <- 1..2, do: Khenes.Listening.save_progress(user_fixture().id, post.id, 9_000, 9_000)
      assert Posts.engagement_for([post.id], nil)[post.id].listener_count == 2
    end
  end

  describe "delete_post/2" do
    test "removes the post, its files and everything attached, and says so" do
      [author, reader] = [user_fixture(), user_fixture()]

      {:ok, url} =
        Khenes.Posts.Storage.put(__ENV__.file, "test/#{Ecto.UUID.generate()}.jpg", "image/jpeg")

      "/uploads/" <> key = url
      on_disk = Path.join(Application.fetch_env!(:khenes, :uploads_local_dir), key)
      assert File.exists?(on_disk)

      {:ok, post} =
        Posts.create_image_post(author.id, %{"title" => "Photo"}, [%{url: url, byte_size: 1}])

      {:ok, _} = Posts.add_comment(reader.id, post.id, "Hi")
      Phoenix.PubSub.subscribe(Khenes.PubSub, "post:#{post.id}")

      assert {:ok, _} = Posts.delete_post(author.id, post.id)
      assert_receive {:post_deleted, id}
      assert id == post.id
      refute File.exists?(on_disk)
      assert Posts.list_for_user(author.id) == []
      assert Notifications.list_for_user(author.id) == []
    end

    test "is only for the author" do
      {:ok, post} = Posts.create_tiding(user_fixture().id, %{"body" => "Mine"})
      assert {:error, :not_found} = Posts.delete_post(user_fixture().id, post.id)
      assert Posts.get_post!(post.id)
    end
  end

  describe "voice tidings" do
    @describetag :tmp_dir

    test "a browser recording becomes an m4a with a length and a waveform", %{tmp_dir: dir} do
      webm = Path.join(dir, "voice.webm")

      {_, 0} =
        System.cmd(
          "ffmpeg",
          ~w(-y -loglevel error -f lavfi -i sine=300:d=2 -c:a libopus) ++ [webm]
        )

      user = user_fixture()
      assert {:ok, post} = Posts.create_voice_post(user.id, %{"title" => "Morning"}, webm)
      assert %{kind: :audio, title: "Morning", waveform: [_ | _]} = post
      assert_in_delta post.duration_ms, 2_000, 150

      [%{media: [%{url: "/media/voices/" <> _ = url, byte_size: bytes}]}] =
        Posts.list_for_user(user.id)

      assert bytes > 0
      assert File.exists?(Khenes.Media.Storage.readable(url))

      {:ok, _} = Posts.delete_post(user.id, post.id)
      refute File.exists?(Khenes.Media.Storage.readable(url))
    end

    test "noise that is not a recording is refused", %{tmp_dir: dir} do
      junk = Path.join(dir, "junk.webm")
      File.write!(junk, "not sound")
      assert {:error, :unreadable} = Posts.create_voice_post(user_fixture().id, %{}, junk)
    end
  end

  describe "recordings around a post" do
    test "more_audio_from offers the author's other recordings, not this one" do
      author = user_fixture()

      audio = fn title ->
        Posts.create_audio_post(author.id, %{"title" => title}, %{url: "/a"})
      end

      {:ok, first} = audio.("First")
      {:ok, _} = audio.("Second")
      {:ok, _} = Posts.create_tiding(author.id, %{"body" => "Words"})

      assert [%{title: "Second"}] = Posts.more_audio_from(first)
    end
  end
end
