defmodule KhenesWeb.VisitorTest do
  use KhenesWeb.ConnCase, async: true

  import Khenes.AccountsFixtures

  alias KhenesWeb.Visitor

  test "someone without an account keeps one id for as long as their session", %{conn: conn} do
    conn = get(conn, ~p"/feed")
    id = get_session(conn, :visitor_id)
    assert is_binary(id)
    assert conn |> get(~p"/gatherings") |> get_session(:visitor_id) == id

    assert %{key: "guest:" <> ^id, user_id: nil, name: "Listener"} =
             Visitor.person(nil, %{"visitor_id" => id})
  end

  # Names are shown to everyone in a room. An address never is.
  test "a member goes by the name on their profile", %{conn: conn} do
    user = user_fixture()
    %{assigns: %{current_scope: scope}} = conn |> log_in_user(user) |> get(~p"/feed")
    person = Visitor.person(scope, %{})
    assert %{key: id, user_id: id} = person
    assert id == user.id
    refute inspect(person) =~ user.email
  end
end
