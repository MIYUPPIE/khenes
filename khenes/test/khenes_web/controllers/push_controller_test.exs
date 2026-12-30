defmodule KhenesWeb.PushControllerTest do
  use KhenesWeb.ConnCase, async: true

  import Khenes.AccountsFixtures
  import Khenes.PlansFixtures

  alias Khenes.Push

  defp renew(conn, body) do
    conn
    |> put_req_header("content-type", "application/json")
    |> post("/push/renew", Jason.encode!(body))
  end

  test "a browser with a new address stays reachable, knowing the old one", %{conn: conn} do
    user = user_fixture()
    old = subscribe(user)
    new = browser()
    body = %{old: old.endpoint, subscription: new.params}
    assert conn |> renew(body) |> response(204)
    assert Khenes.Repo.reload(old).endpoint == new.params["endpoint"]
    assert Push.reachable?(user.id)
    assert conn |> renew(body) |> response(404)
  end

  test "anything else changes nothing", %{conn: conn} do
    old = subscribe(user_fixture())
    bad = Map.put(browser().params, "endpoint", "https://evil.example/x")
    assert conn |> renew(%{old: old.endpoint, subscription: bad}) |> response(404)
    assert conn |> renew(%{old: nil, subscription: %{}}) |> response(404)
    assert conn |> renew(%{}) |> response(400)
    assert Khenes.Repo.reload(old).endpoint == old.endpoint
  end
end
