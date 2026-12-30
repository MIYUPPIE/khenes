defmodule Khenes.PlansTest do
  use Khenes.DataCase, async: true

  import Khenes.AccountsFixtures
  import Khenes.PlansFixtures

  alias Khenes.Gatherings
  alias Khenes.Gatherings.{Gathering, Reminder}
  alias Khenes.{Plans, Posts}
  alias Khenes.Workers.{KeepPlans, NotifyPlan}

  setup do
    %{host: user_fixture()}
  end

  defp news, do: all_enqueued(worker: NotifyPlan) |> Enum.map(& &1.args["news"]) |> Enum.sort()
  defp waiting(host), do: Plans.upcoming({:host, host.id}, nil, 50)

  describe "planning" do
    test "keeps the moment, announces it once in the feed, and tells people", %{host: host} do
      plan = plan_fixture(host, 60 * 24)

      assert plan.status == :scheduled
      assert_in_delta DateTime.diff(plan.scheduled_for, DateTime.utc_now()), 86_400, 5
      assert plan.time_zone == "Africa/Lagos"
      assert [%{kind: :gathering, gathering: %{id: id}}] = Posts.list_feed({:people, [host.id]})
      assert id == plan.id
      assert news() == ["planned"]
    end

    test "says what is missing or cannot be", %{host: host} do
      for {fields, field, words} <- [
            {%{"title" => "  "}, :title, "Give it a title"},
            {%{"local_time" => ""}, :local_time, "Choose a day and a time"},
            {%{"local_time" => "2020-01-01T09:00"}, :local_time, "That time has passed"},
            {%{"local_time" => "2090-01-01T09:00"}, :local_time, "Choose a time within a year"},
            {%{"time_zone" => "Nowhere/Land"}, :local_time,
             "We don't know the time zone of this device"}
          ] do
        assert {:error, changeset} = Plans.plan(host.id, plan_fields(60, fields))
        assert errors_on(changeset)[field] == [words]
      end

      assert Posts.list_feed({:people, [host.id]}) == []
      assert news() == []
    end

    test "twenty at a time are enough", %{host: host} do
      for n <- 1..20, do: plan_fixture(host, 60 * n)
      assert {:error, changeset} = Plans.plan(host.id, plan_fields(60))
      assert %{local_time: ["You have 20 planned already" <> _]} = errors_on(changeset)
    end

    test "several in one evening ring phones once", %{host: host} do
      [first, second] = [plan_fixture(host), plan_fixture(host)]
      assert Plans.may_ring?(first)
      refute Plans.may_ring?(first), "nor twice for the same one"
      refute Plans.may_ring?(second)
      assert Plans.may_ring?(plan_fixture(user_fixture()))
    end
  end

  describe "changing" do
    test "moving it tells who waits, changing the words does not", %{host: host} do
      plan = plan_fixture(host)
      {:ok, plan} = Plans.update(plan, %{"title" => "Evening service"})
      assert plan.title == "Evening service"
      assert news() == ["planned"]

      {:ok, moved} = Plans.update(plan, Map.take(plan_fields(48 * 60), ["local_time"]))
      assert DateTime.diff(moved.scheduled_for, plan.scheduled_for, :hour) == 24
      {:ok, _} = Plans.update(moved, Map.take(plan_fields(50 * 60), ["local_time"]))
      assert news() == ["moved", "planned"], "trying twice is one message"
    end

    test "a new time brings a new reminder", %{host: host} do
      plan = plan_fixture(host) |> move_to(10)
      Plans.tick()
      assert Repo.reload(plan).reminded_at
      {:ok, moved} = Plans.update(plan, Map.take(plan_fields(300), ["local_time"]))
      assert moved.reminded_at == nil
    end

    test "the words can be changed minutes before", %{host: host} do
      plan = plan_fixture(host) |> move_to(-3)
      assert {:ok, %{note: "Bring a friend"}} = Plans.update(plan, %{"note" => "Bring a friend"})
    end

    test "not once it has started", %{host: host} do
      plan = plan_fixture(host)
      :ok = Gatherings.mark_live!(plan.id)
      assert Plans.update(plan, %{"title" => "Late"}) == {:error, :used}
      assert Plans.call_off(plan) == {:error, :used}
    end
  end

  describe "calling it off" do
    test "is told, and stays in the feed as that", %{host: host} do
      plan = plan_fixture(host)
      Phoenix.PubSub.subscribe(Khenes.PubSub, "gathering:#{plan.id}")
      assert {:ok, %{status: :cancelled}} = Plans.call_off(plan)
      assert_receive {:gathering_cancelled, _}
      assert waiting(host) == []
      assert "called_off" in news()

      assert [%{gathering: %{status: :cancelled}}] = Posts.list_feed({:people, [host.id]})
    end

    test "one of a series, or all that is left of it", %{host: host} do
      plan = plan_fixture(host, 60, %{"repeats" => "weekly"})
      {:ok, _} = Plans.call_off(plan, :this)
      assert [next] = waiting(host)
      assert DateTime.diff(next.scheduled_for, plan.scheduled_for, :day) == 7

      {:ok, _} = Plans.call_off(next, :all)
      Plans.tick()
      assert waiting(host) == []
    end
  end

  describe "the studio" do
    test "a plan is not in the way of going live now", %{host: host} do
      plan = plan_fixture(host)
      assert Gatherings.get_active_for_user(host.id) == nil

      {:ok, _} = Plans.open_studio(plan)
      assert Gatherings.get_active_for_user(host.id).id == plan.id

      :ok = Plans.close_studio(plan)
      assert Gatherings.get_active_for_user(host.id) == nil
      assert [_still_planned] = waiting(host)
      assert Gatherings.discard(plan) == {:error, :used}
    end

    test "what is on the air comes first", %{host: host} do
      {:ok, live} = Gatherings.create_gathering(host.id, %{"title" => "Now"})
      :ok = Gatherings.mark_live!(live.id)
      {:ok, _} = host |> plan_fixture() |> Plans.open_studio()
      assert Gatherings.get_active_for_user(host.id).id == live.id
    end

    test "plans count as Gatherings once they happen", %{host: host} do
      plan = plan_fixture(host)
      assert Gatherings.count_for_user(host.id) == 0
      :ok = Gatherings.mark_live!(plan.id)
      assert Gatherings.count_for_user(host.id) == 1
    end
  end

  describe "reminders" do
    test "are asked for once, counted, and taken back", %{host: host} do
      plan = plan_fixture(host)
      [ada, ben] = [user_fixture(), user_fixture()]
      visitor = subscribe(nil)
      Phoenix.PubSub.subscribe(Khenes.PubSub, "gathering:#{plan.id}")

      for _ <- 1..2, do: :ok = Plans.remind(plan.id, {:user, ada.id})
      :ok = Plans.remind(plan.id, {:user, ben.id})
      :ok = Plans.remind(plan.id, {:browser, visitor.id})
      assert_receive {:going, _, 3}

      assert Plans.going([plan.id], ada.id) == %{plan.id => %{count: 3, mine?: true}}
      assert Plans.going([plan.id], host.id)[plan.id].mine? == false

      assert plan.id |> Plans.who_is_going() |> Enum.map(& &1.user_id) |> Enum.sort() ==
               Enum.sort([ada.id, ben.id])

      refute Plans.toggle_reminder(plan.id, {:user, ada.id})
      assert Plans.going([plan.id], nil)[plan.id] == %{count: 2, mine?: false}
      assert Plans.toggle_reminder(plan.id, {:user, ada.id})
    end

    test "not for what is over", %{host: host} do
      plan = plan_fixture(host)
      {:ok, _} = Plans.call_off(plan)
      assert Plans.remind(plan.id, {:user, host.id}) == {:error, :used}
      assert Plans.remind(Ecto.UUID.generate(), {:user, host.id}) == {:error, :used}
    end
  end

  describe "what is coming up" do
    test "soonest first, from the people asked for and what they want to be reminded of", c do
      [later, sooner] = [plan_fixture(c.host, 600), plan_fixture(c.host, 60)]
      other = plan_fixture(user_fixture(), 300)
      me = user_fixture()
      ids = fn source, who -> source |> Plans.upcoming(who) |> Enum.map(& &1.id) end

      assert ids.({:people, [c.host.id]}, nil) == [sooner.id, later.id]

      assert ids.(:everyone, nil) |> Enum.filter(&(&1 in [sooner.id, later.id, other.id])) ==
               [sooner.id, other.id, later.id]

      :ok = Plans.remind(other.id, {:user, me.id})
      assert ids.({:people, [c.host.id]}, me.id) == [sooner.id, other.id, later.id]
      assert ids.({:host, c.host.id}, me.id) == [sooner.id, later.id]
    end

    test "with what is late, until it is given up", %{host: host} do
      plan = plan_fixture(host) |> move_to(-90)
      assert [_] = waiting(host)
      move_to(plan, -121)
      assert waiting(host) == []
    end
  end

  describe "every minute" do
    test "a reminder a quarter of an hour before, once", %{host: host} do
      plan = plan_fixture(host) |> move_to(16)
      Plans.tick()
      assert news() == ["planned"]
      move_to(plan, 15)
      for _ <- 1..3, do: Plans.tick()
      assert news() == ["planned", "soon"]
    end

    test "planned for in five minutes, being told is the reminder", %{host: host} do
      plan_fixture(host, 5)
      Plans.tick()
      assert news() == ["planned"]
    end

    test "a server that was down does not remind people of what began long ago", %{host: host} do
      plan_fixture(host) |> move_to(-40)
      Plans.tick()
      assert news() == ["planned"]
    end

    test "nobody came", %{host: host} do
      [missed, late, preparing] = for _ <- 1..3, do: plan_fixture(host)
      move_to(missed, -121)
      move_to(late, -119)
      move_to(preparing, -200, opened_at: DateTime.utc_now(:second))
      Phoenix.PubSub.subscribe(Khenes.PubSub, "gathering:#{missed.id}")
      Plans.tick()

      assert Repo.reload(missed).status == :missed
      assert Repo.reload(late).status == :scheduled
      assert Repo.reload(preparing).status == :scheduled
      assert_receive {:gathering_cancelled, _}

      assert {:ok, %{status: :scheduled}} = Plans.open_studio(Repo.reload(missed)),
             "better late than never"
    end

    test "the next time is planned while this one is on, for the same people", %{host: host} do
      plan = plan_fixture(host, 60, %{"repeats" => "weekly", "note" => "Psalm 23"})
      [ada, visitor] = [user_fixture(), subscribe(nil)]
      :ok = Plans.remind(plan.id, {:user, ada.id})
      :ok = Plans.remind(plan.id, {:browser, visitor.id})
      Plans.tick()
      assert [_only_this_one] = waiting(host)

      :ok = Gatherings.mark_live!(plan.id)
      for _ <- 1..3, do: Plans.tick()

      assert [next] = waiting(host)
      assert next.local_time == NaiveDateTime.add(plan.local_time, 7, :day)
      assert {next.title, next.note, next.repeats} == {plan.title, "Psalm 23", :weekly}
      refute next.stream_key == plan.stream_key
      assert Plans.going([next.id], ada.id)[next.id] == %{count: 2, mine?: true}
      assert Plans.next_of(Repo.reload(plan)).id == next.id

      assert news() == ["planned"], "nobody is told every week that there is one next week"
      assert length(Posts.list_feed({:people, [host.id]})) == 1
    end

    test "two servers at once plan one", %{host: host} do
      plan = plan_fixture(host, 60, %{"repeats" => "daily"})
      :ok = Gatherings.mark_live!(plan.id)
      plan = Repo.reload(plan)
      assert %Gathering{} = Plans.plan_next(plan)
      assert Plans.plan_next(plan) == nil
      assert [_one] = waiting(host)
    end

    test "after a month without a server the next one is still ahead", %{host: host} do
      plan = plan_fixture(host, 60, %{"repeats" => "weekly"}) |> move_to(-40 * 24 * 60)
      Plans.tick()
      assert Repo.reload(plan).status == :missed
      assert [next] = waiting(host)
      assert DateTime.diff(next.scheduled_for, DateTime.utc_now(), :day) in 0..7
      assert next.local_time.hour == Repo.reload(plan).local_time.hour
    end

    test "making it repeat later, and stopping it", %{host: host} do
      plan = plan_fixture(host)
      {:ok, plan} = Plans.update(plan, %{"repeats" => "daily"})
      assert plan.series_id == plan.id
      {:ok, plan} = Plans.update(plan, %{"repeats" => ""})
      :ok = Gatherings.mark_live!(plan.id)
      Plans.tick()
      assert waiting(host) == []
    end
  end

  test "it is on the timetable, and tidies up at night", %{host: host} do
    {_, cron} =
      :khenes
      |> Application.fetch_env!(Oban)
      |> Keyword.fetch!(:plugins)
      |> List.keyfind(Oban.Plugins.Cron, 0)

    assert {"* * * * *", KeepPlans} in cron[:crontab]
    plan = plan_fixture(host) |> move_to(10)
    assert :ok = perform_job(KeepPlans, %{})
    assert Repo.reload(plan).reminded_at
    assert :ok = perform_job(KeepPlans, %{tidy: true})
  end

  test "a reminder is somebody's", %{host: host} do
    plan = plan_fixture(host)
    assert_raise Ecto.ConstraintError, fn -> Repo.insert!(%Reminder{gathering_id: plan.id}) end
  end
end
