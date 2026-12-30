defmodule KhenesWeb.PlanningTest do
  @moduledoc "A planned Gathering on every page it shows up on, from both sides."
  use KhenesWeb.ConnCase, async: true

  import Khenes.AccountsFixtures
  import Khenes.PlansFixtures
  import Phoenix.LiveViewTest

  alias Khenes.{Gatherings, Plans, Social}

  setup %{conn: conn} do
    [host, fan] = [user_fixture(), user_fixture()]
    {:ok, _} = Social.cling(fan.id, host.id)
    conn = put_connect_params(conn, %{"time_zone" => "Africa/Lagos"})

    %{
      host: host,
      fan: fan,
      guest: conn,
      hers: log_in_user(conn, host),
      theirs: log_in_user(conn, fan)
    }
  end

  defp open(conn, path) do
    {:ok, lv, _html} = live(conn, path)
    lv
  end

  describe "the host" do
    test "plans one and is brought to it", %{hers: conn, host: host} do
      lv = open(conn, ~p"/gatherings/new")
      refute has_element?(lv, "#later")
      lv |> element("#when-later") |> render_click()
      assert has_element?(lv, "#zone", "Lagos time")
      assert has_element?(lv, "#preview", "Coming up")

      fields =
        plan_fields(180, %{"note" => "Psalm 23", "repeats" => "weekly"})
        |> Map.delete("time_zone")

      {:ok, page, _} =
        lv
        |> form("#new-gathering", gathering: fields)
        |> render_submit()
        |> follow_redirect(conn)

      assert [plan] = Plans.upcoming({:host, host.id})

      assert {plan.title, plan.note, plan.repeats, plan.time_zone} ==
               {"Sunday service", "Psalm 23", :weekly, "Africa/Lagos"}

      assert has_element?(page, "#open-studio")
      assert has_element?(page, "#repeats", "Every week")
      assert has_element?(page, "#plan", "Psalm 23")
      refute has_element?(page, "#remind")
    end

    test "is told what is wrong, and keeps what was filled in", %{hers: conn, host: host} do
      lv = open(conn, ~p"/gatherings/new?when=later")

      html =
        lv
        |> form("#new-gathering",
          gathering: %{title: "Old", local_time: "2020-01-01T09:00", note: "Kept"}
        )
        |> render_submit()

      assert html =~ "That time has passed"
      assert html =~ "Kept"
      assert Plans.upcoming({:host, host.id}) == []
    end

    test "changes it on the clock it was planned on", %{host: host, guest: guest} do
      plan = plan_fixture(host)

      away =
        guest |> put_connect_params(%{"time_zone" => "America/New_York"}) |> log_in_user(host)

      lv = open(away, ~p"/gatherings/new?plan=#{plan.id}&edit=1")
      assert has_element?(lv, "#zone", "Lagos time")

      assert has_element?(
               lv,
               ~s(#gathering_local_time[value^="#{Calendar.strftime(plan.local_time, "%Y-%m-%dT%H:%M")}"])
             )

      lv |> form("#new-gathering", gathering: %{title: "Evening service"}) |> render_submit()
      assert %{title: "Evening service", scheduled_for: at} = Gatherings.get!(plan.id)
      assert DateTime.diff(at, plan.scheduled_for) |> abs() < 60
    end

    test "opens the studio for it, and leaves without calling it off", %{hers: conn, host: host} do
      plan = plan_fixture(host)
      assert has_element?(open(conn, ~p"/gatherings/new"), "#plans", plan.title)

      lv = open(conn, ~p"/gatherings/new?plan=#{plan.id}")
      assert has_element?(lv, "#studio")
      assert has_element?(lv, "#due")
      assert Gatherings.get_active_for_user(host.id).id == plan.id
      assert has_element?(open(conn, ~p"/gatherings/new"), "#studio"), "a reload comes back to it"

      assert {:error, {:live_redirect, %{to: to}}} = lv |> element("#discard") |> render_click()
      assert to == ~p"/gatherings/#{plan.id}"
      assert [_] = Plans.upcoming({:host, host.id})
    end

    test "cannot open or change someone else's", %{theirs: conn, host: host} do
      plan = plan_fixture(host, 600, %{"title" => "Not yours"})

      for path <- [
            ~p"/gatherings/new?plan=#{plan.id}",
            ~p"/gatherings/new?plan=#{plan.id}&edit=1",
            ~p"/gatherings/new?plan=nonsense"
          ] do
        lv = open(conn, path)
        assert has_element?(lv, "#setup")
        refute render(lv) =~ plan.title
      end

      lv = open(conn, ~p"/gatherings/#{plan.id}")
      refute has_element?(lv, "#call-off")
      render_click(lv, "call_off", %{"which" => "all"})
      assert Gatherings.get!(plan.id).status == :scheduled
    end

    test "calls off one time of many, or all", %{hers: conn, host: host} do
      plan = plan_fixture(host, 60, %{"repeats" => "daily"})
      lv = open(conn, ~p"/gatherings/#{plan.id}")
      lv |> element("#call-off-this") |> render_click()
      assert has_element?(lv, "#room-status", "Called off")
      assert has_element?(lv, "#next .row")
      assert [next] = Plans.upcoming({:host, host.id})

      conn |> open(~p"/gatherings/#{next.id}") |> element("#call-off-all") |> render_click()
      assert Plans.upcoming({:host, host.id}) == []
    end
  end

  describe "everyone else" do
    test "sees it in the feed, and asks to be reminded there", %{
      theirs: conn,
      host: host,
      fan: fan
    } do
      plan = plan_fixture(host)
      lv = open(conn, ~p"/feed")
      assert has_element?(lv, "#coming-up #plan-#{plan.id}", plan.title)
      assert has_element?(lv, "#posts", "Planned a Gathering")

      lv |> element("#remind-#{plan.id}") |> render_click()
      assert Plans.going?(plan.id, {:user, fan.id})
      assert has_element?(lv, "#remind-#{plan.id}[aria-pressed=true]")
      assert has_element?(lv, "#coming-up", "1 going")
      assert has_element?(lv, "#posts [data-remind][aria-pressed=true]"), "the post knows too"
    end

    test "sees the post turn into what became of it", %{theirs: conn, host: host} do
      plan = plan_fixture(host)
      lv = open(conn, ~p"/feed")
      :ok = Gatherings.mark_live!(plan.id)
      assert has_element?(lv, "#posts .live", "Live now")
      refute has_element?(lv, "#coming-up")
      :ok = Gatherings.mark_ended!(plan.id)
      assert has_element?(lv, "#posts", "It was live")

      other = plan_fixture(host)
      {:ok, _} = Plans.call_off(other)
      assert has_element?(open(conn, ~p"/feed"), "#posts", "Called off")
    end

    test "finds it on the live page and the host's profile, without an account", %{
      guest: conn,
      host: host
    } do
      plan = plan_fixture(host)

      for path <- [~p"/gatherings", ~p"/profile/#{host.id}", ~p"/feed"] do
        lv = open(conn, path)
        assert has_element?(lv, "#coming-up #plan-#{plan.id}")
        # Their browser answers this one, not the page.
        assert has_element?(lv, "#remind-#{plan.id}:not([phx-click]):not([data-flip])")
      end
    end

    test "gets an invitation days before, and a waiting room in the last hour", c do
      plan = plan_fixture(c.host, 3 * 24 * 60)
      lv = open(c.theirs, ~p"/gatherings/#{plan.id}")
      assert has_element?(lv, "#remind")
      assert has_element?(lv, "#calendar-menu")
      refute has_element?(lv, "#waiting")
      refute has_element?(lv, "#chat-form")

      # As if the page had been open until half an hour before.
      soon = move_to(plan, 30)

      :sys.replace_state(lv.pid, fn state ->
        update_in(state.socket.assigns.gathering, &%{&1 | scheduled_for: soon.scheduled_for})
      end)

      send(lv.pid, :doors)
      assert has_element?(lv, "#waiting[data-track*='\"waiting\":true']")
      assert has_element?(lv, "#chat-form")

      :ok = Gatherings.mark_live!(plan.id)
      Phoenix.PubSub.broadcast(Khenes.PubSub, "gathering:#{plan.id}", {:gathering_live, plan.id})
      assert has_element?(lv, "#stage[data-track*='\"waiting\":false']")
      refute has_element?(lv, "#waiting")
    end

    test "sees who is going, as it happens", %{theirs: conn, host: host} do
      plan = plan_fixture(host)
      lv = open(conn, ~p"/gatherings/#{plan.id}")
      refute has_element?(lv, "#going")
      lv |> element("#remind") |> render_click()
      assert has_element?(lv, "#going", ~r/1\s+going/)
      :ok = Plans.remind(plan.id, {:user, user_fixture().id})
      assert has_element?(lv, "#going", ~r/2\s+going/)
    end

    test "sees it moved and called off while looking", %{theirs: conn, host: host} do
      plan = plan_fixture(host)
      lv = open(conn, ~p"/gatherings/#{plan.id}")
      {:ok, moved} = Plans.update(plan, Map.take(plan_fields(72 * 60), ["local_time"]))

      assert has_element?(
               lv,
               ~s(#room-status time[datetime="#{DateTime.to_iso8601(moved.scheduled_for)}"])
             )

      {:ok, _} = Plans.call_off(moved)
      assert has_element?(lv, "#off", "called this one off")
      refute has_element?(lv, "#remind")
    end

    test "a shared link says when, on the host's clock", %{guest: conn, host: host} do
      plan = plan_fixture(host)
      html = conn |> get(~p"/gatherings/#{plan.id}") |> html_response(200)

      assert html =~
               ~r/og:description"[^>]*content="Live with [^"]+ on \w+ \d+ \w+ at \d+:\d\d (AM|PM), Lagos time\."/s
    end

    test "the post has a page of its own", %{theirs: conn, host: host, fan: fan} do
      plan = plan_fixture(host)
      [post] = Khenes.Posts.list_feed({:people, [host.id]})
      lv = open(conn, ~p"/posts/#{post.id}")
      lv |> element("#about-remind") |> render_click()
      assert Plans.going?(plan.id, {:user, fan.id})
      assert has_element?(lv, "#about", "1 going")
      {:ok, _} = Plans.call_off(plan)
      assert has_element?(lv, "#about", "Called off")
    end
  end

  test "no page about a plan carries an em dash", %{theirs: conn, hers: hers, host: host} do
    plan = plan_fixture(host, 30, %{"repeats" => "weekly", "note" => "Bring a friend"})

    for {conn, path} <- [
          {conn, "/gatherings/#{plan.id}"},
          {conn, "/feed"},
          {hers, "/gatherings/#{plan.id}"},
          {hers, "/gatherings/new?when=later"}
        ] do
      html = conn |> get(path) |> html_response(200)
      refute Regex.replace(~r/<script.*?<\/script>|<!--.*?-->/s, html, "") =~ "—", path
    end
  end
end
