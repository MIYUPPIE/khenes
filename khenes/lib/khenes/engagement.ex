defmodule Khenes.Engagement do
  @moduledoc """
  Whether people actually use Khenes, in numbers: how long they listen, how many
  come back on another day, how much they answer each other. Read it before and
  after a change to the interface to see whether the change helped.

  Planning a Gathering is worth it when planned rooms have more people in them
  than the others, and when few plans come to nothing.

      mix khenes.engagement 7
      bin/khenes eval "Khenes.Release.engagement(7)"
  """

  import Ecto.Query

  alias Khenes.Gatherings.{Gathering, Reminder}
  alias Khenes.Listening.Listen
  alias Khenes.Posts.{Comment, Post, Reaction}
  alias Khenes.Push.Subscription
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
      # Announcing a Gathering is not saying something.
      {"posts", since(where(Post, [p], p.kind != :gathering), since)},
      {"reactions", since(Reaction, since)},
      {"comments", since(Comment, since)},
      {"new clings", since(Cling, since)},
      {"rooms", count(from g in Gathering, where: g.started_at >= ^since)},
      {"people in rooms", people_in(from g in Gathering, where: g.started_at >= ^since)},
      {"rooms that were planned", count(planned(since))},
      {"people in planned rooms", people_in(planned(since))},
      {"plans that came to nothing",
       count(
         from g in Gathering,
           where: g.status in [:cancelled, :missed] and g.scheduled_for >= ^since
       )},
      {"reminders asked for", since(Reminder, since)},
      {"people we can reach when it is closed",
       Repo.one(from s in Subscription, select: count(s.user_id, :distinct))}
    ]
  end

  defp planned(since),
    do: from(g in Gathering, where: g.started_at >= ^since and not is_nil(g.scheduled_for))

  defp people_in(rooms), do: Repo.one(from g in rooms, select: sum(g.listeners)) || 0

  @doc "The same numbers as text, one per line."
  def report(days \\ 7) do
    lines = for {label, n} <- summary(days), do: String.pad_leading("#{n}", 8) <> "  " <> label
    Enum.join(["Last #{days} days" | lines], "\n")
  end

  defp since(schema, since), do: count(from r in schema, where: r.inserted_at >= ^since)
  defp count(query), do: Repo.aggregate(query, :count)
end
