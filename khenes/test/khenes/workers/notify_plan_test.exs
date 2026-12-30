defmodule Khenes.Workers.NotifyPlanTest do
  use Khenes.DataCase, async: true

  import Khenes.AccountsFixtures
  import Khenes.PlansFixtures

  alias Khenes.{Gatherings, Notifications, Plans, Push, Social}
  alias Khenes.Workers.{NotifyGatheringLive, NotifyPlan, SendPush}

  setup do
    [host, clinger, asked, stranger] = for _ <- 1..4, do: user_fixture()
    {:ok, _} = Social.cling(clinger.id, host.id)
    plan = plan_fixture(host, 60)
    :ok = Plans.remind(plan.id, {:user, asked.id})
    visitor = subscribe(nil)
    :ok = Plans.remind(plan.id, {:browser, visitor.id})

    phones =
      Map.new([host: host, clinger: clinger, asked: asked, stranger: stranger], fn {who, user} ->
        {who, subscribe(user).id}
      end)

    %{
      host: host,
      clinger: clinger,
      asked: asked,
      stranger: stranger,
      plan: plan,
      phones: Map.put(phones, :visitor, visitor.id)
    }
  end

  defp run(plan, news),
    do: assert(:ok = perform_job(NotifyPlan, %{gathering_id: plan.id, news: news}))

  defp inbox(user), do: user.id |> Notifications.list_for_user() |> Enum.map(& &1.type)

  # Who is told what on their phone, by the names above.
  defp rung(c) do
    for job <- all_enqueued(worker: SendPush), id <- job.args["subscription_ids"], into: %{} do
      {who, _} = Enum.find(c.phones, fn {_who, phone} -> phone == id end)
      {who, job.args["message"]}
    end
  end

  test "planned: whoever clings to the host", c do
    run(c.plan, "planned")
    assert inbox(c.clinger) == [:gathering_planned]
    assert inbox(c.asked) == []
    assert %{clinger: message} = rung = rung(c)
    assert map_size(rung) == 1
    assert message["title"] =~ ~r/ is going live \{when\}$/
    assert message["at"] == DateTime.to_iso8601(c.plan.scheduled_for)
    assert message["path"] == "/gatherings/#{c.plan.id}"
  end

  test "soon: whoever asked, with an account or without, and the host to the studio", c do
    Phoenix.PubSub.subscribe(Khenes.PubSub, "user:#{c.asked.id}:notifications")
    run(c.plan, "soon")
    assert inbox(c.asked) == [:gathering_soon]
    assert inbox(c.clinger) == []

    assert_receive {:notification_created,
                    %{
                      type: :gathering_soon,
                      gathering: %{title: "Sunday service"},
                      actor: %{profile: _}
                    }}

    rung = rung(c)
    assert rung |> Map.keys() |> Enum.sort() == [:asked, :host, :visitor]
    assert rung.host["path"] == "/gatherings/new?plan=#{c.plan.id}"
    assert rung.host["body"] =~ "2 people are waiting"

    assert Enum.all?(
             all_enqueued(worker: SendPush),
             &(&1.args["urgent"] and &1.args["ttl"] == 1800)
           )
  end

  test "moved and called off: whoever asked", c do
    run(c.plan, "moved")
    assert inbox(c.asked) == [:gathering_moved]
    {:ok, _} = Plans.call_off(c.plan)
    run(c.plan, "called_off")
    assert Enum.sort(inbox(c.asked)) == [:gathering_cancelled, :gathering_moved]
    assert c |> rung() |> Map.keys() |> Enum.sort() == [:asked, :visitor]
  end

  test "what is no longer true is not said", c do
    :ok = Gatherings.mark_live!(c.plan.id)
    for news <- ~w(planned soon moved called_off), do: run(c.plan, news)
    assert rung(c) == %{}
    assert inbox(c.asked) == [] and inbox(c.clinger) == []
  end

  test "live: everyone who clings or asked, once each, and not the host", c do
    {:ok, _} = Social.cling(c.asked.id, c.host.id)
    # The host hears about that; it is not what this is about.
    Repo.delete_all(Oban.Job)
    :ok = Plans.remind(c.plan.id, {:user, c.host.id})
    Phoenix.PubSub.subscribe(Khenes.PubSub, "user:#{c.asked.id}:notifications")
    assert :ok = perform_job(NotifyGatheringLive, %{gathering_id: c.plan.id})

    assert_receive {:gathering_live_notification, _, _, "Sunday service"}
    assert inbox(c.asked) == [:gathering_live]
    assert inbox(c.clinger) == [:gathering_live]
    assert inbox(c.host) |> Enum.member?(:gathering_live) == false
    assert c |> rung() |> Map.keys() |> Enum.sort() == [:asked, :clinger, :visitor]
    ids = Enum.flat_map(all_enqueued(worker: SendPush), & &1.args["subscription_ids"])
    assert ids == Enum.uniq(ids)
  end

  test "someone who switched it off is not rung, unless they asked", c do
    for user <- [c.clinger, c.asked], do: {:ok, _} = Push.allow(user, "live", false)
    assert :ok = perform_job(NotifyGatheringLive, %{gathering_id: c.plan.id})
    assert c |> rung() |> Map.keys() |> Enum.sort() == [:asked, :visitor]
    assert inbox(c.clinger) == [:gathering_live], "the inbox has everything"
  end
end
