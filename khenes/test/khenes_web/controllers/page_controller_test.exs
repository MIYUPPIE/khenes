defmodule KhenesWeb.PageControllerTest do
  use KhenesWeb.ConnCase, async: true

  import Khenes.AccountsFixtures

  alias Khenes.{Gatherings, Posts}

  defp home(conn), do: conn |> get(~p"/") |> html_response(200) |> LazyHTML.from_document()
  defp has?(page, selector), do: page |> LazyHTML.query(selector) |> Enum.any?()

  test "says what this is and how to begin", %{conn: conn} do
    page = home(conn)
    assert has?(page, "main h1")
    assert has?(page, "main a[href='/users/register']")
    assert has?(page, "main a[href='/users/log-in']")
    refute has?(page, "#home-rooms")
    refute has?(page, "#home-recordings")
  end

  test "lets a visitor hear what is there before asking for anything", %{conn: conn} do
    user = user_fixture()
    {:ok, room} = Gatherings.create_gathering(user.id, %{"title" => "Vigil"})
    :ok = Gatherings.mark_live!(room.id)

    [first | _] =
      for n <- 1..4 do
        {:ok, post} =
          Posts.create_audio_post(user.id, %{"title" => "River #{n}"}, %{url: "/media/#{n}.m4a"})

        post
      end

    page = home(conn)
    assert has?(page, "#home-rooms a[href='/gatherings/#{room.id}']")
    assert page |> LazyHTML.query("#home-recordings [data-track]") |> Enum.count() == 3
    refute has?(page, "#home-#{first.id}")
  end

  test "members go to their feed", %{conn: conn} do
    conn = conn |> log_in_user(user_fixture()) |> get(~p"/")
    assert redirected_to(conn) == ~p"/feed"
  end
end
