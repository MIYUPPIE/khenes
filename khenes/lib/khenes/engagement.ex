defmodule Khenes.Engagement do
  @moduledoc """
  Whether people actually use Khenes, in numbers: how long they listen, how many
  come back on another day, how much they answer each other. Read it before and
  after a change to the interface to see whether the change helped.

      mix khenes.engagement 7
      bin/khenes eval "Khenes.Release.engagement(7)"
  """

  import Ecto.Query

  alias Khenes.Gatherings.Gathering
  alias Khenes.Listening.Listen
  alias Khenes.Posts.{Comment, Post, Reaction}
  alias Khenes.Repo
  alias Khenes.Social.Cling

  @doc "The last `days` days, as an ordered list of `{label, number}`."
  def summary(days \\ 7) do
    since = DateTime.add(DateTime.utc_now(:second), -days, :day)
    first_day = Date.add(Date.utc_today(), 1 - days)
    listening = from d in "listening_days", where: d.day >= ^first_day

    minutes = Repo.one(from d in listening, select: type(sum(d.heard_ms), :integer)) || 0

    per_person =
      Repo.all(from d in listening, group_by: d.user_id, select: count(d.day))

    [
      {"minutes listened", div(minutes, 60_000)},
      {"people who listened", length(per_person)},
      {"came back on another day", Enum.count(per_person, &(&1 > 1))},
      {"recordings heard to the end", count(from l in Listen, where: l.finished_at >= ^since)},
      {"posts", since(Post, since)},
      {"reactions", since(Reaction, since)},
      {"comments", since(Comment, since)},
      {"new clings", since(Cling, since)},
      {"rooms", count(from g in Gathering, where: g.started_at >= ^since)},
      {"people in rooms",
       Repo.one(from g in Gathering, where: g.started_at >= ^since, select: sum(g.listeners)) || 0}
    ]
  end

  @doc "The same numbers as text, one per line."
  def report(days \\ 7) do
    lines = for {label, n} <- summary(days), do: String.pad_leading("#{n}", 8) <> "  " <> label
    Enum.join(["Last #{days} days" | lines], "\n")
  end

  defp since(schema, since), do: count(from r in schema, where: r.inserted_at >= ^since)
  defp count(query), do: Repo.aggregate(query, :count)
end
