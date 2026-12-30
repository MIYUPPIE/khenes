defmodule KhenesWeb.ClingsLiveTest do
  use KhenesWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Khenes.AccountsFixtures

  alias Khenes.{Profiles, Social}

  # Bob clings to Alice, Alice clings to Carol.
  setup do
    [alice, bob, carol] = [user_fixture(), user_fixture(), user_fixture()]
    {:ok, _} = Social.cling(bob.id, alice.id)
    {:ok, _} = Social.cling(alice.id, carol.id)
    %{alice: alice, bob: bob, carol: carol}
  end

  defp clingers(conn, owner) do
    {:ok, lv, _html} = live(conn, ~p"/profile/#{owner.id}/clingers")
    lv
  end

  test "each list has its people, and one leads to the other", %{conn: conn} = c do
    lv = clingers(conn, c.alice)
    assert has_element?(lv, "nav.tabs a[aria-current=page]", "1 Clinger")
    assert has_element?(lv, "#person-#{c.bob.id}", Profiles.get_or_create!(c.bob).display_name)
    refute has_element?(lv, "#person-#{c.carol.id}")

    lv |> element("nav.tabs a[href$='/clings']") |> render_click()
    assert_patch(lv, ~p"/profile/#{c.alice.id}/clings")
    assert has_element?(lv, "nav.tabs a[aria-current=page]", "1 Cling")
    assert has_element?(lv, "#person-#{c.carol.id}")
    refute has_element?(lv, "#person-#{c.bob.id}")
  end

  test "an empty list says so, and tells its owner what to do", %{conn: conn, bob: bob} do
    assert has_element?(clingers(conn, bob), "#nobody", "Nobody clings to")
    assert has_element?(clingers(log_in_user(conn, bob), bob), "#nobody", "Go live or post")
  end

  test "clinging from the list goes on and off", %{
    conn: conn,
    alice: alice,
    bob: bob,
    carol: carol
  } do
    lv = clingers(log_in_user(conn, carol), alice)
    button = "#person-#{bob.id}-cling"

    lv |> element(button) |> render_click()
    assert has_element?(lv, "#{button}[aria-pressed=true]")
    assert Social.clinging?(carol.id, bob.id)

    lv |> element(button) |> render_click()
    assert has_element?(lv, "#{button}[aria-pressed=false]")
    refute Social.clinging?(carol.id, bob.id)
  end

  test "clinging needs an account", %{conn: conn, alice: alice, bob: bob} do
    assert {:error, {:live_redirect, %{to: "/users/log-in"}}} =
             conn |> clingers(alice) |> element("#person-#{bob.id}-cling") |> render_click()
  end

  test "you are named, and cannot cling to yourself", %{conn: conn, alice: alice, bob: bob} do
    lv = clingers(log_in_user(conn, bob), alice)
    assert has_element?(lv, "#person-#{bob.id}", "You")
    refute has_element?(lv, "#person-#{bob.id}-cling")
  end

  test "the numbers follow while the page is open", %{conn: conn, alice: alice, carol: carol} do
    lv = clingers(conn, alice)
    {:ok, _} = Social.cling(carol.id, alice.id)
    assert has_element?(lv, "nav.tabs a[aria-current=page]", "2 Clingers")
  end

  test "an unknown id is a 404", %{conn: conn} do
    assert_raise Ecto.NoResultsError, fn ->
      live(conn, ~p"/profile/#{Ecto.UUID.generate()}/clingers")
    end
  end
end
