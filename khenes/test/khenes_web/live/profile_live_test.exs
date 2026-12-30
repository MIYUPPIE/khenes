defmodule KhenesWeb.ProfileLiveTest do
  use KhenesWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Khenes.AccountsFixtures

  alias Khenes.{Gatherings, Posts, Profiles, Social}

  setup do
    %{alice: user_fixture(), bob: user_fixture()}
  end

  # `viewer` nil is someone without an account.
  defp open(conn, viewer, owner, query \\ %{}) do
    conn = if viewer, do: log_in_user(conn, viewer), else: conn
    {:ok, lv, _html} = live(conn, ~p"/profile/#{owner.id}?#{query}")
    lv
  end

  # The row of numbers, e.g. "0 Posts, 0 Gatherings, 1 Clinger, 0 Clings".
  defp stats(lv) do
    lv
    |> element("#stats")
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("span")
    |> Enum.map(&(&1 |> LazyHTML.text() |> String.trim()))
    |> Enum.chunk_every(2)
    |> Enum.map_join(", ", &Enum.join(&1, " "))
  end

  defp tiny_jpeg do
    {:ok, image} = Image.new(20, 20, color: [200, 30, 30])
    {:ok, binary} = Image.write(image, :memory, suffix: ".jpg")
    binary
  end

  defp one_of_each(user) do
    {:ok, tiding} = Posts.create_tiding(user.id, %{"body" => "Some words"})

    {:ok, photos} =
      Posts.create_image_post(user.id, %{"title" => "Some photos"}, [
        %{url: "/uploads/a.jpg", byte_size: 1}
      ])

    {:ok, recording} =
      Posts.create_audio_post(
        user.id,
        %{"title" => "Some sound", "duration_ms" => 180_000},
        %{url: "/uploads/clip.m4a", byte_size: 1}
      )

    %{"tidings" => tiding, "photos" => photos, "recordings" => recording}
  end

  describe "someone's page" do
    test "has their name, their numbers and a way to cling", %{conn: conn, bob: bob} do
      lv = open(conn, nil, bob)
      assert has_element?(lv, "h1", Profiles.get_or_create!(bob).display_name)
      assert stats(lv) == "0 Posts, 0 Gatherings, 0 Clingers, 0 Clings"
      assert has_element?(lv, "#cling[aria-pressed=false]")
      assert has_element?(lv, "#nothing")
    end

    test "never shows an email address, not even to its owner", c do
      for viewer <- [nil, c.bob, c.alice] do
        refute c.conn |> open(viewer, c.alice) |> element("main") |> render() =~ c.alice.email
      end
    end

    test "offers nothing of the owner's to others", %{conn: conn, alice: alice, bob: bob} do
      for viewer <- [nil, alice] do
        lv = open(conn, viewer, bob)

        for id <- ~w(edit edit-profile composer avatar-form cover-form),
            do: refute(has_element?(lv, "##{id}"))
      end

      lv = open(conn, bob, bob)

      for id <- ~w(edit edit-profile composer avatar-form cover-form),
          do: assert(has_element?(lv, "##{id}"))

      refute has_element?(lv, "#cling")
    end

    test "an unknown id is a 404", %{conn: conn} do
      assert_raise Ecto.NoResultsError, fn -> live(conn, ~p"/profile/#{Ecto.UUID.generate()}") end
    end

    test "says who it is where the link is shared", %{conn: conn, alice: alice} do
      {:ok, profile} =
        Profiles.update_profile(Profiles.get_or_create!(alice), %{
          "display_name" => "Alice",
          "tagline" => "Voice of the morning show"
        })

      html = conn |> get(~p"/profile/#{alice.id}") |> html_response(200)
      page = LazyHTML.from_document(html)

      meta = fn name ->
        page |> LazyHTML.query("meta[property='#{name}']") |> LazyHTML.attribute("content")
      end

      assert [title] = meta.("og:title")
      assert title =~ profile.display_name
      assert meta.("og:description") == ["Voice of the morning show"]
    end
  end

  describe "their posts" do
    test "are all there, and can be narrowed to one kind", %{conn: conn, alice: alice} do
      posts = one_of_each(alice)
      lv = open(conn, nil, alice)
      for {_, post} <- posts, do: assert(has_element?(lv, "#post-#{post.id}"))

      for {show, post} <- posts do
        lv |> element("nav.tabs a[href$='?show=#{show}']") |> render_click()
        assert has_element?(lv, "nav.tabs a[aria-current=page][href$='?show=#{show}']")
        assert has_element?(lv, "#post-#{post.id}")

        for {other, hidden} <- posts,
            other != show,
            do: refute(has_element?(lv, "#post-#{hidden.id}"))
      end
    end

    test "a link to one kind opens on it, and an unknown kind shows all", c do
      posts = one_of_each(c.alice)
      lv = open(c.conn, nil, c.alice, show: "photos")
      assert has_element?(lv, "#post-#{posts["photos"].id}")
      refute has_element?(lv, "#post-#{posts["tidings"].id}")

      lv = open(c.conn, nil, c.alice, show: "nonsense")
      for {_, post} <- posts, do: assert(has_element?(lv, "#post-#{post.id}"))
    end

    test "strangers' posts are not among them", %{conn: conn, alice: alice, bob: bob} do
      {:ok, post} = Posts.create_tiding(bob.id, %{"body" => "By Bob"})
      refute conn |> open(nil, alice) |> has_element?("#post-#{post.id}")
    end

    test "one's own are written here and appear at once", %{conn: conn, alice: alice} do
      lv = open(conn, alice, alice)
      lv |> element("#compose") |> render_click()

      lv
      |> form("#tiding-form", tiding: %{body: "God moved mightily today"})
      |> render_submit()

      assert has_element?(lv, "#posts article", "God moved mightily today")
      assert stats(lv) =~ "1 Post,"

      [post] = Posts.list_for_user(alice.id)
      lv |> element("#delete-#{post.id}") |> render_click()
      lv |> element("#delete-post button", "Delete") |> render_click()
      refute has_element?(lv, "#post-#{post.id}")
      assert stats(lv) =~ "0 Posts,"
    end

    test "from someone else wait behind a button, but are counted", c do
      lv = open(c.conn, nil, c.alice)
      {:ok, post} = Posts.create_tiding(c.alice.id, %{"body" => "Just now"})
      assert stats(lv) =~ "1 Post,"
      refute has_element?(lv, "#post-#{post.id}")
      lv |> element("#fresh") |> render_click()
      assert has_element?(lv, "#post-#{post.id}")
    end
  end

  describe "clinging" do
    test "needs an account", %{conn: conn, bob: bob} do
      lv = open(conn, nil, bob)

      assert {:error, {:live_redirect, %{to: "/users/log-in"}}} =
               lv |> element("#cling") |> render_click()
    end

    test "goes on and off, and the number follows", %{conn: conn, alice: alice, bob: bob} do
      lv = open(conn, alice, bob)

      lv |> element("#cling") |> render_click()
      assert has_element?(lv, "#cling[aria-pressed=true]")
      assert stats(lv) =~ "1 Clinger,"
      assert Social.clinging?(alice.id, bob.id)

      lv |> element("#cling") |> render_click()
      assert has_element?(lv, "#cling[aria-pressed=false]")
      assert stats(lv) =~ "0 Clingers,"
      refute Social.clinging?(alice.id, bob.id)
    end

    test "by someone else is counted while the page is open", c do
      lv = open(c.conn, nil, c.bob)
      {:ok, _} = Social.cling(c.alice.id, c.bob.id)
      assert stats(lv) =~ "1 Clinger,"
    end

    test "the numbers lead to the people", %{conn: conn, alice: alice} do
      lv = open(conn, nil, alice)
      assert has_element?(lv, "#stats a[href='/profile/#{alice.id}/clings']")

      {:ok, _lv, html} =
        lv
        |> element("#stats a[href='/profile/#{alice.id}/clingers']")
        |> render_click()
        |> follow_redirect(conn)

      assert html =~ "Nobody clings to"
    end
  end

  test "a room of theirs shows while it is live, and only then", c do
    {:ok, room} = Gatherings.create_gathering(c.bob.id, %{"title" => "Sunday service"})
    {:ok, other} = Gatherings.create_gathering(c.alice.id, %{"title" => "Somewhere else"})
    :ok = Gatherings.mark_live!(other.id)

    lv = open(c.conn, c.alice, c.bob)
    refute has_element?(lv, "#live-banner")

    :ok = Gatherings.mark_live!(room.id)
    assert has_element?(lv, "#live-banner[href='/gatherings/#{room.id}']", "Sunday service")

    :ok = Gatherings.mark_ended!(room.id)
    refute has_element?(lv, "#live-banner")
  end

  describe "pictures" do
    for {name, field} <- [avatar: :avatar_url, cover: :cover_url] do
      test "a new #{name} shows as soon as it is chosen", %{conn: conn, alice: alice} do
        {:ok, _} = Posts.create_tiding(alice.id, %{"body" => "Good morning"})
        lv = open(conn, alice, alice)

        lv
        |> file_input("##{unquote(name)}-form", unquote(name), [
          %{name: "new.jpg", content: tiny_jpeg(), type: "image/jpeg"}
        ])
        |> render_upload("new.jpg")

        url = Map.fetch!(Profiles.get_or_create!(alice), unquote(field))
        assert is_binary(url)
        assert has_element?(lv, "main [style*='#{url}']")

        if unquote(name) == :avatar do
          for place <- ["header", "#composer", "#posts"],
              do: assert(has_element?(lv, "#{place} [style*='#{url}']"), place)
        end
      end
    end

    test "a file that is no picture is refused with a reason", %{conn: conn, alice: alice} do
      lv = open(conn, alice, alice)

      lv
      |> file_input("#avatar-form", :avatar, [
        %{name: "new.jpg", content: "not a picture", type: "image/jpeg"}
      ])
      |> render_upload("new.jpg")

      assert render(lv) =~ "a picture we can use"
      assert Profiles.get_or_create!(alice).avatar_url == nil
    end
  end

  describe "editing" do
    test "changes the page and closes the form", %{conn: conn, alice: alice} do
      lv = open(conn, alice, alice)

      lv
      |> form("#edit-profile-form",
        profile: %{
          display_name: "Alice of Ayingba",
          tagline: "Voice of the morning show",
          bio: "I love gospel radio."
        }
      )
      |> render_submit()

      assert_push_event(lv, "dialog", %{id: "edit-profile", open: false})
      assert has_element?(lv, "h1", "Alice of Ayingba")
      assert has_element?(lv, "header p", "Voice of the morning show")
      assert has_element?(lv, "header", "I love gospel radio.")
      assert %{display_name: "Alice of Ayingba"} = Profiles.get_or_create!(alice)
    end

    test "says what is wrong before it is saved", %{conn: conn, alice: alice} do
      lv = open(conn, alice, alice)
      html = lv |> form("#edit-profile-form", profile: %{display_name: ""}) |> render_change()
      assert html =~ "can&#39;t be blank"
    end

    test "takes only what the form asks for, whatever is sent", c do
      lv = open(c.conn, c.alice, c.alice)

      render_hook(lv, "save_profile", %{
        "profile" => %{
          "display_name" => "Alice",
          "avatar_url" => "https://elsewhere.example/track.gif",
          "cover_url" => "https://elsewhere.example/track.gif",
          "user_id" => c.bob.id
        }
      })

      assert %{display_name: "Alice", avatar_url: nil, cover_url: nil} =
               Profiles.get_or_create!(c.alice)
    end

    @tag :capture_log
    test "someone else's page is not possible, whatever is sent", c do
      Process.flag(:trap_exit, true)
      lv = open(c.conn, c.alice, c.bob)

      catch_exit(render_hook(lv, "save_profile", %{"profile" => %{"display_name" => "Mine"}}))
      refute Profiles.get_or_create!(c.bob).display_name == "Mine"
    end
  end
end
