defmodule Khenes.Plans do
  @moduledoc """
  Gatherings that are planned for a moment, so that people know before it starts
  and can ask to be reminded.

  A plan is a `Khenes.Gatherings.Gathering` with `scheduled_for`. Planning one
  puts an announcement in the feed and tells the host's clingers; from there:

    * people ask to be reminded (`remind/2`), which is also how "12 going" is
      counted. Fifteen minutes before, they are told, and so is the host.
    * the host opens its studio (`open_studio/1`) and goes live from there, like
      any other room. Everyone who clings to them or asked is told.
    * or they move it, call it off, or never come. Two hours late it is `:missed`.

  One that repeats is a row per time. As soon as one is on the air, over or
  called off, the next is planned with the same reminders (`plan_next/1`), and
  without telling everybody again.

  Nothing here waits for a timer of its own: `tick/1` runs every minute, does what
  is due and leaves the rest. A server that was down for an hour catches up, and
  a time that was moved needs no job to be found and cancelled.
  """

  import Ecto.Query

  alias Khenes.Gatherings
  alias Khenes.Gatherings.{Clock, Gathering, Reminder}
  alias Khenes.{Posts, Repo, Social}
  alias Khenes.Workers.NotifyPlan

  @soon_s 15 * 60
  @missed_s 2 * 60 * 60
  # A host whose studio is open is still coming, but not the next day.
  @studio_s 12 * 60 * 60
  # Every plan is told to everyone who clings to its host.
  @most_plans 20
  # Planning a whole month in one evening rings each phone once.
  @quiet_s 6 * 60 * 60

  # ── The host ──────────────────────────────────────────────────────────

  @doc """
  Plans a Gathering, announces it in the feed and tells the host's clingers.
  `attrs`: `title`, `note`, `local_time` and `time_zone` of the host, `repeats`.
  """
  def plan(user_id, attrs) do
    id = Ecto.UUID.generate()
    now = DateTime.utc_now(:second)

    changeset =
      %Gathering{id: id, user_id: user_id, stream_key: Gatherings.new_stream_key()}
      |> Gathering.plan_changeset(attrs, now)
      |> in_a_series(id)
      |> already_soon(now)
      |> not_too_many(user_id)

    with {:ok, gathering} <- Repo.insert(changeset),
         {:ok, _post} <- Posts.announce(gathering) do
      Gatherings.changed(gathering.id)
      tell(gathering, "planned")
      {:ok, gathering}
    end
  end

  @doc "What the form shows before anything is wrong with it."
  def change(gathering \\ %Gathering{}, attrs \\ %{}),
    do: Gathering.plan_changeset(gathering, attrs)

  @doc """
  Changes a plan. When it is moved, whoever asked to be reminded is told.
  `{:error, :used}` once it has started or was called off.
  """
  def update(%Gathering{} = gathering, attrs) do
    now = DateTime.utc_now(:second)
    before = Repo.get(Gathering, gathering.id)

    if before && Gathering.planned?(before) do
      changeset = before |> Gathering.plan_changeset(attrs, now) |> in_a_series(before.id)
      moved? = Map.has_key?(changeset.changes, :scheduled_for)

      changeset =
        if moved?,
          do: changeset |> Ecto.Changeset.put_change(:reminded_at, nil) |> already_soon(now),
          else: changeset

      with {:ok, gathering} <- Repo.update(changeset) do
        Gatherings.changed(gathering.id)
        broadcast(gathering, {:gathering_moved, gathering.id})
        # A host trying a few times in a row is one message, about the last.
        if moved?, do: tell(gathering, "moved", schedule_in: 60, unique: [period: 120])
        {:ok, gathering}
      end
    else
      {:error, :used}
    end
  end

  # The id of the first one names the series. Once in it, always in it: the times
  # that have been are part of it too.
  defp in_a_series(changeset, id) do
    repeats = Ecto.Changeset.get_field(changeset, :repeats)
    series = Ecto.Changeset.get_field(changeset, :series_id)

    if repeats && !series,
      do: Ecto.Changeset.put_change(changeset, :series_id, id),
      else: changeset
  end

  # Planned for a few minutes from now: being told so is the reminder.
  defp already_soon(changeset, now) do
    at = Ecto.Changeset.get_field(changeset, :scheduled_for)

    if at && DateTime.diff(at, now) <= @soon_s,
      do: Ecto.Changeset.put_change(changeset, :reminded_at, now),
      else: changeset
  end

  defp not_too_many(changeset, user_id) do
    if changeset.valid? and Repo.aggregate(waiting(user_id), :count) >= @most_plans,
      do:
        Ecto.Changeset.add_error(
          changeset,
          :local_time,
          "You have #{@most_plans} planned already. Call one off first"
        ),
      else: changeset
  end

  @doc """
  Calls a plan off and tells whoever was waiting for it. Of one that repeats,
  `:this` skips this time only and `:all` ends the series.
  """
  def call_off(%Gathering{id: id}, which \\ :all) do
    set = if which == :all, do: [status: :cancelled, repeats: nil], else: [status: :cancelled]

    Gathering
    |> where([g], g.id == ^id and g.status == :scheduled and not is_nil(g.scheduled_for))
    |> select([g], g)
    |> Repo.update_all(set: set)
    |> case do
      {1, [gathering]} ->
        Gatherings.changed(id)
        broadcast(gathering, {:gathering_cancelled, id})
        tell(gathering, "called_off")
        if gathering.repeats, do: plan_next(gathering)
        {:ok, gathering}

      {0, _} ->
        {:error, :used}
    end
  end

  @doc "The host is getting ready: from now on it is the room they come back to."
  def open_studio(%Gathering{id: id}) do
    Gathering
    |> where([g], g.id == ^id and g.status in [:scheduled, :missed])
    |> select([g], g)
    # One they were too late for is on again.
    |> Repo.update_all(set: [status: :scheduled, opened_at: DateTime.utc_now(:second)])
    |> case do
      {1, [gathering]} -> {:ok, gathering}
      {0, _} -> {:error, :used}
    end
  end

  @doc "The host leaves the studio without having gone live. The plan stands."
  def close_studio(%Gathering{id: id}) do
    Gathering |> where(id: ^id, status: :scheduled) |> Repo.update_all(set: [opened_at: nil])
    :ok
  end

  # ── Everyone else ─────────────────────────────────────────────────────

  @doc """
  Asks to be reminded. `who` is `{:user, id}`, or `{:browser, subscription_id}` for
  a visitor. Asking twice is asking once.
  """
  def remind(gathering_id, who) do
    case Repo.get(Gathering, gathering_id) do
      %{status: :scheduled} = gathering ->
        Repo.insert!(reminder(gathering_id, who), on_conflict: :nothing)
        going_changed(gathering)

      _ ->
        {:error, :used}
    end
  end

  def forget(gathering_id, who) do
    gathering_id |> mine(who) |> Repo.delete_all()
    if gathering = Repo.get(Gathering, gathering_id), do: going_changed(gathering), else: :ok
  end

  @doc "What the button does. Returns whether they will be reminded now."
  def toggle_reminder(gathering_id, who) do
    if going?(gathering_id, who) do
      forget(gathering_id, who)
      false
    else
      remind(gathering_id, who) == :ok
    end
  end

  def going?(gathering_id, who), do: gathering_id |> mine(who) |> Repo.exists?()

  defp mine(gathering_id, {:user, id}),
    do: where(Reminder, gathering_id: ^gathering_id, user_id: ^id)

  defp mine(gathering_id, {:browser, id}),
    do: where(Reminder, gathering_id: ^gathering_id, subscription_id: ^id)

  defp reminder(gathering_id, {:user, id}), do: %Reminder{gathering_id: gathering_id, user_id: id}

  defp reminder(gathering_id, {:browser, id}),
    do: %Reminder{gathering_id: gathering_id, subscription_id: id}

  # Only for whoever has it open. A list of many has better things to do than draw
  # itself again each time one person presses a button.
  defp going_changed(gathering) do
    broadcast(gathering, {:going, gathering.id, going([gathering.id], nil)[gathering.id].count})
    :ok
  end

  @doc """
  For each of these Gatherings how many want to be reminded, and whether `user_id`
  does: `%{id => %{count: n, mine?: bool}}`.
  """
  def going(gathering_ids, user_id) do
    counts =
      from(r in Reminder,
        where: r.gathering_id in ^gathering_ids,
        group_by: r.gathering_id,
        select: {r.gathering_id, count(r.id)}
      )
      |> Repo.all()
      |> Map.new()

    mine =
      if user_id do
        from(r in Reminder,
          where: r.gathering_id in ^gathering_ids and r.user_id == ^user_id,
          select: r.gathering_id
        )
        |> Repo.all()
        |> MapSet.new()
      else
        MapSet.new()
      end

    Map.new(gathering_ids, &{&1, %{count: Map.get(counts, &1, 0), mine?: &1 in mine}})
  end

  @doc "A few of the members who will be there, for their faces."
  def who_is_going(gathering_id, most \\ 6) do
    from(r in Reminder,
      where: r.gathering_id == ^gathering_id and not is_nil(r.user_id),
      join: u in assoc(r, :user),
      join: p in assoc(u, :profile),
      order_by: [r.inserted_at, r.id],
      limit: ^most,
      select: %{key: u.id, user_id: u.id, name: p.display_name, avatar_url: p.avatar_url}
    )
    |> Repo.all()
  end

  @doc "The members who asked to be reminded of a Gathering."
  def reminded_ids(gathering_id) do
    from(r in Reminder,
      where: r.gathering_id == ^gathering_id and not is_nil(r.user_id),
      select: r.user_id
    )
    |> Repo.all()
  end

  @doc """
  What is coming up, soonest first, including what should have started and has
  not. From `:everyone`, from `{:people, ids}`, or from `{:host, id}`. Whatever
  `user_id` asked to be reminded of is always in it.
  """
  def upcoming(source, user_id \\ nil, limit \\ 10) do
    asked =
      if user_id, do: from(r in Reminder, where: r.user_id == ^user_id, select: r.gathering_id)

    Gathering
    |> where([g], g.status == :scheduled and not is_nil(g.scheduled_for))
    |> where([g], g.scheduled_for > ^DateTime.add(DateTime.utc_now(:second), -@missed_s))
    |> from_source(source, asked)
    |> order_by([g], asc: g.scheduled_for, asc: g.id)
    |> limit(^limit)
    |> preload(user: :profile)
    |> Repo.all()
  end

  @doc "The next time of a Gathering that repeats, if there is one planned."
  def next_of(%Gathering{series_id: nil}), do: nil

  def next_of(%Gathering{id: id, series_id: series_id}) do
    from(g in Gathering,
      where: g.series_id == ^series_id and g.id != ^id and g.status == :scheduled,
      preload: [user: :profile]
    )
    |> Repo.one()
  end

  defp from_source(query, :everyone, _asked), do: query
  defp from_source(query, {:host, id}, _asked), do: where(query, [g], g.user_id == ^id)
  defp from_source(query, {:people, ids}, nil), do: where(query, [g], g.user_id in ^ids)

  defp from_source(query, {:people, ids}, asked),
    do: where(query, [g], g.user_id in ^ids or g.id in subquery(asked))

  defp waiting(user_id) do
    where(
      Gathering,
      [g],
      g.user_id == ^user_id and g.status == :scheduled and not is_nil(g.scheduled_for)
    )
  end

  # ── The clock ─────────────────────────────────────────────────────────

  @doc """
  What is due at `now`: reminders, plans nobody came to, and the next time of what
  repeats. Safe to run as often as you like, also twice at once.
  """
  def tick(now \\ DateTime.utc_now(:second)) do
    for gathering <- claim_soon(now), do: tell(gathering, "soon")

    for %{id: id} = gathering <- claim_missed(now) do
      Gatherings.changed(id)
      broadcast(gathering, {:gathering_cancelled, id})
    end

    Enum.each(unfinished_series(), &plan_next(&1, now))
  end

  # Marking and finding in one step, so two servers cannot both find it.
  defp claim_soon(now) do
    until = DateTime.add(now, @soon_s)

    from(g in Gathering,
      where: g.status == :scheduled and is_nil(g.reminded_at),
      where: g.scheduled_for <= ^until and g.scheduled_for > ^DateTime.add(now, -@soon_s),
      select: g
    )
    |> Repo.update_all(set: [reminded_at: now])
    |> elem(1)
  end

  defp claim_missed(now) do
    from(g in Gathering,
      where: g.status == :scheduled and g.scheduled_for < ^DateTime.add(now, -@missed_s),
      where: is_nil(g.opened_at) or g.opened_at < ^DateTime.add(now, -@studio_s),
      select: g
    )
    |> Repo.update_all(set: [status: :missed, opened_at: nil])
    |> elem(1)
  end

  # The latest of each series, where that one is no longer waiting.
  defp unfinished_series do
    latest =
      from g in Gathering,
        where: not is_nil(g.series_id),
        distinct: g.series_id,
        order_by: [asc: g.series_id, desc: g.scheduled_for]

    from(g in subquery(latest), where: g.status != :scheduled and not is_nil(g.repeats))
    |> Repo.all()
  end

  @doc """
  Plans the next time of a Gathering that repeats, with the same people to remind.
  Times that have passed meanwhile are skipped. `nil` if it is planned already.
  """
  def plan_next(%Gathering{} = last, now \\ DateTime.utc_now(:second)) do
    {local, at} = next_time(last, now)

    next = %Gathering{
      user_id: last.user_id,
      stream_key: Gatherings.new_stream_key(),
      title: last.title,
      note: last.note,
      local_time: local,
      time_zone: last.time_zone,
      scheduled_for: at,
      repeats: last.repeats,
      series_id: last.series_id
    }

    Repo.transaction(fn ->
      # Someone else may have been first: one waits per series.
      with %{id: id} when id != nil <- Repo.insert!(next, on_conflict: :nothing, returning: true),
           %Gathering{} = next <- Repo.get(Gathering, id) do
        same_reminders(last.id, id)
        next
      else
        _ -> nil
      end
    end)
    |> case do
      {:ok, nil} -> nil
      {:ok, next} -> tap(next, &Gatherings.changed(&1.id))
    end
  end

  defp next_time(%{local_time: local, time_zone: zone, repeats: repeats} = last, now) do
    local = Clock.next(local, repeats)
    {:ok, at} = Clock.to_utc(local, zone)

    if DateTime.compare(at, now) == :gt,
      do: {local, at},
      else: next_time(%{last | local_time: local}, now)
  end

  defp same_reminders(from_id, to_id) do
    query =
      from r in Reminder,
        where: r.gathering_id == ^from_id,
        select: %{
          id: fragment("gen_random_uuid()"),
          gathering_id: type(^to_id, :binary_id),
          user_id: r.user_id,
          subscription_id: r.subscription_id,
          # Since when they want to be reminded: nobody asked again.
          inserted_at: r.inserted_at
        }

    Repo.insert_all(Reminder, query)
  end

  # ── Telling people ────────────────────────────────────────────────────

  @doc """
  Whether a new plan may ring phones: not when another of the same host just did.
  Says yes once.
  """
  def may_ring?(%Gathering{id: id, user_id: user_id}) do
    since = DateTime.add(DateTime.utc_now(:second), -@quiet_s)

    recent =
      from g in Gathering,
        where: g.user_id == ^user_id and g.id != ^id and g.announced_at > ^since

    if Repo.exists?(recent) do
      false
    else
      {n, _} =
        Gathering
        |> where([g], g.id == ^id and is_nil(g.announced_at))
        |> Repo.update_all(set: [announced_at: DateTime.utc_now(:second)])

      n == 1
    end
  end

  @doc "Who hears that it was planned: everyone who clings to the host."
  def audience(%Gathering{user_id: user_id}), do: Social.clinger_ids(user_id)

  defp tell(gathering, news, opts \\ []) do
    %{gathering_id: gathering.id, news: news} |> NotifyPlan.new(opts) |> Oban.insert!()
  end

  defp broadcast(gathering, message),
    do: Phoenix.PubSub.broadcast(Khenes.PubSub, "gathering:#{gathering.id}", message)
end
