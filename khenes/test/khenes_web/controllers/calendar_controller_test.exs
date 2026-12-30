defmodule KhenesWeb.CalendarControllerTest do
  use KhenesWeb.ConnCase, async: true

  import Khenes.AccountsFixtures
  import Khenes.PlansFixtures

  alias Khenes.{Gatherings, Plans, Repo}
  alias KhenesWeb.CalendarController

  defp file(conn, plan), do: conn |> get(~p"/gatherings/#{plan.id}/calendar.ics") |> response(200)
  defp unfold(ics), do: String.replace(ics, "\r\n ", "")

  test "an event any calendar can read", %{conn: conn} do
    plan =
      plan_fixture(user_fixture(), 600, %{
        "title" => "Prayer, praise; \\ and Yorùbá songs",
        "note" => "Bring a friend.\nDoors open early, #{String.duplicate("ọ̀rẹ́ ", 40)}"
      })

    ics = file(conn, plan)
    assert get_resp_type(conn, plan) =~ "text/calendar"
    assert String.ends_with?(ics, "END:VCALENDAR\r\n")
    refute ics =~ ~r/[^\r]\n/
    assert ics |> String.split("\r\n") |> Enum.all?(&(byte_size(&1) <= 75 and String.valid?(&1)))

    event = unfold(ics)
    assert event =~ "UID:#{plan.id}@khenes\r\n"
    assert event =~ "DTSTART:#{Calendar.strftime(plan.scheduled_for, "%Y%m%dT%H%M%SZ")}\r\n"
    assert event =~ ~S(SUMMARY:Prayer\, praise\; \\ and Yorùbá songs)
    assert event =~ ~S(Bring a friend.\nDoors open early\, ọ̀rẹ́)
    assert event =~ "/gatherings/#{plan.id}"
    assert event =~ "TRIGGER:-PT10M"
  end

  defp get_resp_type(conn, plan) do
    conn
    |> get(~p"/gatherings/#{plan.id}/calendar.ics")
    |> get_resp_header("content-type")
    |> hd()
  end

  test "adding it again after it was called off says so", %{conn: conn} do
    plan = plan_fixture(user_fixture())
    assert file(conn, plan) =~ "STATUS:CONFIRMED"
    {:ok, plan} = Plans.call_off(plan)
    assert file(conn, plan) =~ "STATUS:CANCELLED"
  end

  test "only what was planned has a time to put in one", %{conn: conn} do
    {:ok, now} = Gatherings.create_gathering(user_fixture().id, %{"title" => "Now"})

    for id <- [now.id, Ecto.UUID.generate(), "nonsense"] do
      assert_error_sent 404, fn -> get(conn, ~p"/gatherings/#{id}/calendar.ics") end
    end
  end

  test "the same for Google's" do
    plan = plan_fixture(user_fixture()) |> Repo.preload(user: :profile)

    %URI{host: "calendar.google.com", query: query} =
      plan |> CalendarController.google_url() |> URI.parse()

    fields = URI.decode_query(query)
    start = Calendar.strftime(plan.scheduled_for, "%Y%m%dT%H%M%SZ")
    assert String.starts_with?(fields["dates"], start <> "/")
    assert fields["text"] == plan.title
    assert fields["details"] =~ "/gatherings/#{plan.id}"
  end
end
