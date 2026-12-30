defmodule Khenes.PushTest do
  use Khenes.DataCase, async: true

  import ExUnit.CaptureLog
  import Khenes.AccountsFixtures
  import Khenes.PlansFixtures

  alias Khenes.{Plans, Push}
  alias Khenes.Push.Subscription
  alias Khenes.Workers.SendPush

  # Answers for the push service, and passes on what it was sent.
  defp service(status \\ 201) do
    test = self()

    Req.Test.stub(Push, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      send(test, {:sent, conn.request_path, Map.new(conn.req_headers), body})
      status = if is_function(status), do: status.(conn.request_path), else: status
      Plug.Conn.send_resp(conn, status, "")
    end)
  end

  defp message, do: %{"title" => "Ada is live", "path" => "/gatherings/1"}
  defp jobs, do: all_enqueued(worker: SendPush)
  defp reached, do: jobs() |> Enum.flat_map(& &1.args["subscription_ids"]) |> Enum.sort()

  describe "a browser" do
    test "belongs to whoever is signed in there now" do
      [ada, ben] = [user_fixture(), user_fixture()]
      browser = browser()
      subscribe(ada, browser)
      assert Push.reachable?(ada.id)
      subscribe(ben, browser)
      refute Push.reachable?(ada.id)
      assert Push.reachable?(ben.id)
      subscribe(nil, browser)
      refute Push.reachable?(ben.id)
      assert Repo.aggregate(Subscription, :count) == 1
    end

    test "is only taken from push services we know, or we could be sent anywhere" do
      for endpoint <- [
            "http://fcm.googleapis.com/x",
            "https://localhost/x",
            "https://169.254.169.254/latest/meta-data",
            "https://fcm.googleapis.com.evil.example/x",
            "https://notgoogle.com/x",
            "https://evilpush.apple.com.example/x",
            "https://fcm.googleapis.com:8443/x",
            "https://user@fcm.googleapis.com/x",
            "https://notpush.apple.com/x",
            "",
            nil
          ] do
        params = Map.put(browser().params, "endpoint", endpoint)
        assert {:error, %Ecto.Changeset{}} = Push.subscribe(nil, params), inspect(endpoint)
      end

      for host <-
            ~w(fcm.googleapis.com jmt17.google.com updates.push.services.mozilla.com web.push.apple.com
                     wns2-by3p.notify.windows.com) do
        params = Map.put(browser().params, "endpoint", "https://#{host}/x")
        assert {:ok, _} = Push.subscribe(nil, params), host
      end
    end

    test "with keys that are none is refused" do
      good = browser().params

      for keys <- [
            %{},
            nil,
            %{"p256dh" => "aGk", "auth" => "aGk"},
            Map.put(good["keys"], "auth", 5)
          ] do
        assert {:error, _} = Push.subscribe(nil, Map.put(good, "keys", keys))
      end

      assert {:error, _} = Push.subscribe(nil, "nonsense")
    end

    test "can take a new address when it knows the old one" do
      ada = user_fixture()
      old = subscribe(ada)
      new = browser()
      assert {:ok, %{user_id: id, endpoint: endpoint}} = Push.renew(old.endpoint, new.params)
      assert {id, endpoint} == {ada.id, new.params["endpoint"]}
      assert Push.renew(old.endpoint, new.params) == {:error, :unknown}
      assert Push.renew(nil, new.params) == {:error, :unknown}
    end

    test "nobody needs more than ten" do
      ada = user_fixture()
      for _ <- 1..12, do: subscribe(ada)
      assert Repo.aggregate(where(Subscription, user_id: ^ada.id), :count) == 10
    end

    test "of a visitor is forgotten when nothing is planned for it" do
      plan = plan_fixture(user_fixture())

      [idle, waiting, fresh, member] = [
        subscribe(nil),
        subscribe(nil),
        subscribe(nil),
        subscribe(user_fixture())
      ]

      :ok = Plans.remind(plan.id, {:browser, waiting.id})
      ids = [idle.id, waiting.id, member.id]
      long_ago = DateTime.add(DateTime.utc_now(:second), -31, :day)
      Repo.update_all(from(s in Subscription, where: s.id in ^ids), set: [updated_at: long_ago])

      assert Push.forget_visitors() == 1
      left = Subscription |> Repo.all() |> MapSet.new(& &1.id)
      assert left == MapSet.new([waiting.id, fresh.id, member.id])
    end
  end

  describe "who gets it" do
    test "all browsers of those who allow it, and of anyone for what they asked" do
      [ada, ben, _nobody] = [user_fixture(), user_fixture(), user_fixture()]
      hers = [subscribe(ada).id, subscribe(ada).id]
      his = subscribe(ben).id
      {:ok, _} = Push.allow(ben, "live", false)

      Push.to_users([ada.id, ben.id], "live", message())
      assert reached() == Enum.sort(hers)
      Push.to_users([ben.id], :asked, message())
      assert his in reached()
    end

    test "hearts stay quiet until someone wants them" do
      ada = user_fixture()
      assert ada.push_kinds == ~w(live planned replies)
      subscribe(ada)
      Push.to_users([ada.id], "reactions", message())
      assert jobs() == []
      {:ok, _} = Push.allow(ada, "reactions", true)
      Push.to_users([ada.id], "reactions", message())
      assert [_] = jobs()
    end

    test "a hundred at a time" do
      ada = user_fixture()
      now = DateTime.utc_now(:second)

      rows =
        for n <- 1..230 do
          %{
            id: Ecto.UUID.generate(),
            user_id: ada.id,
            endpoint: "https://fcm.googleapis.com/#{n}",
            p256dh: "x",
            auth: "x",
            inserted_at: now,
            updated_at: now
          }
        end

      Repo.insert_all(Subscription, rows)
      Push.to_users([ada.id], "live", message())

      assert jobs() |> Enum.map(&length(&1.args["subscription_ids"])) |> Enum.sort() == [
               30,
               100,
               100
             ]
    end
  end

  describe "sending" do
    test "only that browser can read it" do
      service()
      browser = browser()
      subscription = subscribe(user_fixture(), browser)
      assert Push.deliver(subscription, message(), ttl: 60, urgent?: true) == :ok

      assert_receive {:sent, path, headers, body}
      assert String.ends_with?(subscription.endpoint, path)
      assert headers["ttl"] == "60"
      assert headers["urgency"] == "high"
      assert headers["authorization"] =~ ~r/^vapid t=.+, k=#{Push.public_key()}$/
      assert read(browser, body) == message()
    end

    test "it says how it is encrypted, or no browser could read it" do
      # Asked of the request itself: Req.Test takes this header off on the way.
      request = Push.request(subscribe(nil), message(), [])
      assert {"content-encoding", "aes128gcm"} in request[:headers]
      assert request[:redirect] == false
    end

    test "a browser that is gone is forgotten" do
      for status <- [404, 410] do
        service(status)
        subscription = subscribe(user_fixture())
        assert Push.deliver(subscription, message()) == :gone
        refute Repo.reload(subscription)
      end
    end

    test "those that failed get it again, later each time, and nobody gets it twice" do
      ada = user_fixture()
      [fine, broken] = [subscribe(ada, browser("fine")), subscribe(ada, browser("broken"))]
      service(&if(&1 =~ "broken", do: 503, else: 201))

      args = %{
        subscription_ids: [fine.id, broken.id],
        message: message(),
        ttl: 3600,
        urgent: true
      }

      log = capture_log(fn -> assert :ok = perform_job(SendPush, args) end)
      assert log =~ "1 push messages failed (try 1)"

      assert [again] = jobs()
      assert again.args["subscription_ids"] == [broken.id]
      assert again.args["try"] == 2
      assert again.args["ttl"] == 3585
      assert DateTime.diff(again.scheduled_at, DateTime.utc_now()) in 10..15
    end

    test "but not for ever, and not once it is worth nothing" do
      service(503)
      ids = [subscribe(user_fixture()).id]
      args = %{subscription_ids: ids, message: message(), ttl: 3600, urgent: false}

      capture_log(fn ->
        assert :ok = perform_job(SendPush, Map.put(args, :try, 4))
        assert :ok = perform_job(SendPush, %{args | ttl: 10})
      end)

      assert jobs() == []
    end
  end
end
