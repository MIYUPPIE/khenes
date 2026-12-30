defmodule Khenes.Gatherings.ClockTest do
  use Khenes.DataCase, async: true

  alias Khenes.Gatherings.Clock

  test "nine in the morning is another moment in every place" do
    for {zone, utc} <- [
          {"Africa/Lagos", ~U[2027-01-03 08:00:00Z]},
          {"Europe/London", ~U[2027-01-03 09:00:00Z]},
          {"America/New_York", ~U[2027-01-03 14:00:00Z]},
          {"Asia/Kolkata", ~U[2027-01-03 03:30:00Z]},
          {"UTC", ~U[2027-01-03 09:00:00Z]}
        ] do
      assert Clock.to_utc(~N[2027-01-03 09:00:00], zone) == {:ok, utc}, zone
    end
  end

  test "it stays nine when the clocks change" do
    # London goes forward on 28 March 2027.
    assert Clock.to_utc(~N[2027-03-21 09:00:00], "Europe/London") ==
             {:ok, ~U[2027-03-21 09:00:00Z]}

    assert Clock.to_utc(~N[2027-03-28 09:00:00], "Europe/London") ==
             {:ok, ~U[2027-03-28 08:00:00Z]}

    # Half past one does not exist that night.
    assert Clock.to_utc(~N[2027-03-28 01:30:00], "Europe/London") ==
             {:ok, ~U[2027-03-28 01:30:00Z]}
  end

  test "what is not a time zone is refused, and nothing after it breaks" do
    for zone <- ["Mars/Olympus", "", "FOO-3", "'; drop table users; --", nil, 5] do
      assert Clock.to_utc(~N[2027-01-03 09:00:00], zone) == {:error, :unknown_zone}
    end

    assert {:ok, _} = Clock.to_utc(~N[2027-01-03 09:00:00], "Africa/Lagos")
  end

  test "it works the same outside a transaction, which no other test here is" do
    # Every test runs inside one. This once hid that planning only worked in tests.
    task =
      Task.async(fn ->
        Ecto.Adapters.SQL.Sandbox.unboxed_run(Khenes.Repo, fn ->
          {Clock.to_utc(~N[2027-01-03 09:00:00], "Africa/Lagos"),
           Clock.to_utc(~N[2027-01-03 09:00:00], "Mars/Olympus")}
        end)
      end)

    assert Task.await(task) == {{:ok, ~U[2027-01-03 08:00:00Z]}, {:error, :unknown_zone}}
  end

  test "the next time" do
    sunday = ~N[2027-01-03 09:00:00]
    assert Clock.next(sunday, :daily) == ~N[2027-01-04 09:00:00]
    assert Clock.next(sunday, :weekly) == ~N[2027-01-10 09:00:00]
    assert Clock.next(sunday, :fortnightly) == ~N[2027-01-17 09:00:00]
    friday = ~N[2027-01-08 09:00:00]
    assert Clock.next(friday, :weekdays) == ~N[2027-01-11 09:00:00]
  end

  test "a time zone by its place" do
    assert Clock.place("Africa/Lagos") == "Lagos"
    assert Clock.place("America/New_York") == "New York"
    assert Clock.place("America/Argentina/Buenos_Aires") == "Buenos Aires"
    assert Clock.place("UTC") == "UTC"
  end
end
