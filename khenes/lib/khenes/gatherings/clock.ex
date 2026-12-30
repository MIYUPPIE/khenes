defmodule Khenes.Gatherings.Clock do
  @moduledoc """
  Clocks on walls, and the one everybody shares. A host plans for nine in the
  morning where they live; everyone else has to be told what time that is for
  them, and next Sunday it is still nine even if the clocks changed in between.

  Postgres knows every time zone and when its clocks change, so it does the
  converting and no list of our own can go out of date.
  """

  alias Khenes.Repo

  # Asking for a zone that does not exist is an error, and an error would undo the
  # transaction this may be part of. So it is looked up first.
  @convert """
  select case when exists (select from pg_timezone_names where name = $2)
    then $1::timestamp at time zone $2 at time zone 'UTC' end
  """

  @zone ~r{\A(UTC|[A-Za-z_]+(/[A-Za-z0-9_+\-]+)+)\z}

  @doc """
  The moment a clock in `zone` shows `local`. A time that is skipped when the
  clocks go forward becomes the one an hour later.
  """
  @spec to_utc(NaiveDateTime.t(), String.t()) :: {:ok, DateTime.t()} | {:error, :unknown_zone}
  def to_utc(%NaiveDateTime{} = local, zone) do
    with true <- is_binary(zone) and zone =~ @zone,
         {:ok, %{rows: [[%NaiveDateTime{} = utc]]}} <-
           Repo.query(@convert, [local, zone], log: false) do
      {:ok, utc |> DateTime.from_naive!("Etc/UTC") |> DateTime.truncate(:second)}
    else
      _ -> {:error, :unknown_zone}
    end
  end

  @repeats [:daily, :weekdays, :weekly, :fortnightly]

  @doc "How often a Gathering can come back."
  def repeats, do: @repeats

  @doc "What the clock on the wall shows the next time."
  @spec next(NaiveDateTime.t(), atom()) :: NaiveDateTime.t()
  def next(local, :daily), do: NaiveDateTime.add(local, 1, :day)
  def next(local, :weekly), do: NaiveDateTime.add(local, 7, :day)
  def next(local, :fortnightly), do: NaiveDateTime.add(local, 14, :day)

  def next(local, :weekdays) do
    next = NaiveDateTime.add(local, 1, :day)
    if Date.day_of_week(next) in 1..5, do: next, else: next(next, :weekdays)
  end

  @doc "The place a time zone is named after: \"Africa/Lagos\" is \"Lagos\"."
  def place("UTC"), do: "UTC"
  def place(zone), do: zone |> String.split("/") |> List.last() |> String.replace("_", " ")
end
