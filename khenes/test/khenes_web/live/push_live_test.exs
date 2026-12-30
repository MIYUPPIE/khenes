defmodule KhenesWeb.PushLiveTest do
  @moduledoc "The dock's line for being reached while Khenes is closed, and the switches."
  use KhenesWeb.ConnCase, async: true

  import ExUnit.CaptureLog
  import Khenes.AccountsFixtures
  import Khenes.PlansFixtures
  import Phoenix.LiveViewTest

  alias Khenes.{Accounts, Plans, Push}

  defp dock(conn) do
    {:ok, lv, _html} = live_isolated(conn, KhenesWeb.DockLive)
    lv
  end

  test "a browser is handed from one person to the next", %{conn: conn} do
    ada = user_fixture()
    browser = browser()
    lv = conn |> log_in_user(ada) |> dock()
    render_hook(lv, "push_on", %{"subscription" => browser.params})
    assert_reply(lv, %{ok: true})
    assert Push.reachable?(ada.id)

    guest = dock(conn)
    render_hook(guest, "push_on", %{"subscription" => browser.params})
    refute Push.reachable?(ada.id), "she signed out here"

    render_hook(lv, "push_on", %{"subscription" => browser.params})
    render_hook(lv, "push_off", %{"endpoint" => browser.params["endpoint"]})
    refute Push.reachable?(ada.id)

    log =
      capture_log(fn ->
        for bad <- [%{"endpoint" => "https://localhost"}, "nonsense", nil] do
          render_hook(lv, "push_on", %{"subscription" => bad})
          assert_reply(lv, %{ok: false})
        end
      end)

    assert log =~ ~s(Refused a push subscription at "localhost")
  end

  test "a visitor is reminded without an account", %{conn: conn} do
    plan = plan_fixture(user_fixture())
    browser = browser()
    lv = dock(conn)

    ask =
      &render_hook(lv, "remind_here", %{"id" => &1, "on" => &2, "subscription" => browser.params})

    ask.(plan.id, true)
    assert_reply(lv, %{ok: true})
    assert Plans.going([plan.id], nil)[plan.id].count == 1
    ask.(plan.id, false)
    assert Plans.going([plan.id], nil)[plan.id].count == 0

    ask.("nonsense", true)
    assert_reply(lv, %{ok: false})
    {:ok, _} = Plans.call_off(plan)
    ask.(plan.id, true)
    assert_reply(lv, %{ok: false})
  end

  test "what may ring is chosen where notifications are read", %{conn: conn} do
    user = user_fixture()
    {:ok, lv, _html} = conn |> log_in_user(user) |> live(~p"/notifications")
    assert has_element?(lv, "#allow-live[checked]")
    refute has_element?(lv, "#allow-reactions[checked]")
    lv |> element("#allow-live") |> render_click()
    lv |> element("#allow-reactions") |> render_click()
    refute has_element?(lv, "#allow-live[checked]")
    assert Enum.sort(Accounts.get_user!(user.id).push_kinds) == ~w(planned reactions replies)
    render_click(lv, "allow", %{"kind" => "everything"})
    assert length(Accounts.get_user!(user.id).push_kinds) == 3
  end
end
