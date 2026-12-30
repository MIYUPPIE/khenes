defmodule KhenesWeb.PostLive.ComposerTest do
  use KhenesWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Khenes.AccountsFixtures

  alias Khenes.Posts

  setup %{conn: conn} do
    user = user_fixture()
    %{conn: log_in_user(conn, user), user: user}
  end

  defp open(conn, what \\ nil) do
    {:ok, lv, _html} = live(conn, ~p"/feed")
    if what, do: lv |> element(what) |> render_click()
    lv
  end

  defp jpeg do
    {:ok, image} = Image.new(20, 20, color: [200, 30, 30])
    {:ok, binary} = Image.write(image, :memory, suffix: ".jpg")
    binary
  end

  defp photo(name, content \\ jpeg()), do: %{name: name, content: content, type: "image/jpeg"}

  # One after the other, as someone would who goes back for another.
  defp choose(lv, photos) do
    for photo <- photos do
      lv |> file_input("#image-upload-form", :images, [photo]) |> render_upload(photo.name)
    end
  end

  describe "words" do
    test "are published at the top, and the composer closes", %{conn: conn, user: user} do
      lv = open(conn, "#compose")

      lv
      |> form("#tiding-form", tiding: %{body: "God moved mightily today"})
      |> render_submit()

      assert_push_event(lv, "published", %{draft: "tiding:" <> _})
      refute has_element?(lv, "#tiding-form")
      assert has_element?(lv, "#posts article", "God moved mightily today")
      assert [%{kind: :tiding}] = Posts.list_for_user(user.id)
    end

    test "that are only spaces are refused and kept", %{conn: conn, user: user} do
      lv = open(conn, "#compose")
      lv |> form("#tiding-form", tiding: %{body: "   "}) |> render_submit()
      assert has_element?(lv, "#composer-error")
      assert has_element?(lv, "#tiding-form")
      assert Posts.list_for_user(user.id) == []
    end

    test "the form is open again after a lost connection", %{conn: conn} do
      lv = conn |> put_connect_params(%{"composing" => "tiding"}) |> open()
      assert has_element?(lv, "#tiding-form [data-draft]")

      lv = conn |> put_connect_params(%{"composing" => "anything else"}) |> open()
      refute has_element?(lv, "#composer form")
    end
  end

  describe "photos" do
    test "are published together, with a caption", %{conn: conn, user: user} do
      lv = open(conn, "#compose-photos")
      choose(lv, [photo("one.jpg"), photo("two.jpg")])
      lv |> form("#image-upload-form", %{"title" => "Ayingba"}) |> render_submit()

      refute has_element?(lv, "#image-upload-form")
      assert [%{kind: :image_set, title: "Ayingba", media: [_, _]}] = Posts.list_for_user(user.id)
      assert has_element?(lv, "#posts [data-carousel] [data-counter]", "1/2")
    end

    test "a caption is not lost when a photo is taken out again", %{conn: conn} do
      lv = open(conn, "#compose-photos")
      choose(lv, [photo("one.jpg"), photo("two.jpg")])

      lv |> form("#image-upload-form", %{"title" => "Ayingba"}) |> render_change()
      lv |> element("button[aria-label='Remove two.jpg']") |> render_click()
      assert has_element?(lv, "#photo-caption[value='Ayingba']")

      assert lv
             |> render()
             |> LazyHTML.from_fragment()
             |> LazyHTML.query("figure")
             |> Enum.count() == 1
    end

    test "a file that is not a picture is turned down", %{conn: conn, user: user} do
      lv = open(conn, "#compose-photos")
      choose(lv, [photo("one.jpg", "not a picture")])
      lv |> form("#image-upload-form", %{"title" => ""}) |> render_submit()

      assert lv |> element("#composer-error") |> render() =~ "isn&#39;t a picture"
      assert Posts.list_for_user(user.id) == []
    end
  end

  describe "voice" do
    @describetag :tmp_dir

    # What a browser hands over: opus in webm.
    defp sound(dir) do
      path = Path.join(dir, "voice.webm")

      {_, 0} =
        System.cmd(
          "ffmpeg",
          ~w(-hide_banner -loglevel error -f lavfi -i sine=frequency=300:duration=2 -c:a libopus) ++
            [path]
        )

      File.read!(path)
    end

    defp record(lv, content) do
      lv |> element("#voice-recorder") |> render_hook("recorder", %{"step" => "live"})
      lv |> element("#voice-recorder") |> render_hook("recorder", %{"step" => "review"})

      lv
      |> file_input("#voice-form", :voice, [
        %{name: "voice.webm", content: content, type: "audio/webm"}
      ])
      |> render_upload("voice.webm")
    end

    test "is recorded, titled and published", %{conn: conn, user: user, tmp_dir: dir} do
      lv = open(conn, "#compose-voice")
      refute has_element?(lv, "#voice-title")

      record(lv, sound(dir))
      lv |> form("#voice-form", %{"title" => "Good morning"}) |> render_submit()

      assert [%{kind: :audio, title: "Good morning", waveform: [_ | _]} = post] =
               Posts.list_for_user(user.id)

      assert_in_delta post.duration_ms, 2_000, 150
      assert has_element?(lv, "#track-#{post.id} [data-play]")
      refute has_element?(lv, "#voice-form")
    end

    test "starting again throws the first try away", %{conn: conn, user: user, tmp_dir: dir} do
      lv = open(conn, "#compose-voice")
      record(lv, "the first try")
      lv |> element("#voice-recorder") |> render_hook("recorder", %{"step" => "idle"})
      refute has_element?(lv, "#voice-title")

      record(lv, sound(dir))
      lv |> form("#voice-form", %{"title" => ""}) |> render_submit()
      assert [%{kind: :audio}] = Posts.list_for_user(user.id)
    end

    test "without any sound in it is turned down", %{conn: conn, user: user} do
      lv = open(conn, "#compose-voice")
      record(lv, "just noise on the line")
      lv |> form("#voice-form", %{"title" => ""}) |> render_submit()
      assert lv |> element("#composer-error") |> render() =~ "no sound"
      assert Posts.list_for_user(user.id) == []
    end
  end

  test "it can be closed, and is one line again", %{conn: conn} do
    lv = open(conn, "#compose-photos")
    choose(lv, [photo("one.jpg")])
    lv |> element("#close-composer") |> render_click()
    assert has_element?(lv, "#compose")

    lv |> element("#compose-photos") |> render_click()
    refute has_element?(lv, "figure")
  end
end
