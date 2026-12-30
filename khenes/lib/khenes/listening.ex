defmodule Khenes.Listening do
  @moduledoc """
  Where each person is in each recording, and how much they have heard.

  The player reports in every few seconds. That one row per person per
  recording is what lets someone stop on their phone and carry on at their
  desk, what fills "Continue listening", and what tells an author how many
  people listened. Time heard is also added up per person per day, live rooms
  included, which is how `Khenes.Engagement` knows who came back.
  """

  import Ecto.Query

  alias Khenes.Listening.Listen
  alias Khenes.Posts.Post
  alias Khenes.Repo

  # A report can only claim the time since the last one, so a broken or
  # dishonest client cannot invent hours.
  @max_heard_ms 60_000
  # Stopping in the last seconds counts as having finished.
  @tail_ms 10_000
  # Less than this is a tap, not a listen.
  @started_ms 5_000

  @doc """
  Records that `user_id` is at `position_ms` in a recording and has heard
  `heard_ms` more of it. Returns `:ok`, or `:error` if it is not a recording.
  """
  def save_progress(user_id, post_id, position_ms, heard_ms) do
    case Repo.get_by(Post, id: post_id, kind: :audio) do
      nil ->
        :error

      post ->
        now = DateTime.utc_now(:second)
        heard = heard_ms |> max(0) |> min(@max_heard_ms)
        position = max(position_ms, 0)
        finished_at = if finished?(post, position), do: now

        # Reaching the end puts the marker back at the start for next time.
        position = if finished_at, do: 0, else: position

        Repo.insert!(
          %Listen{
            user_id: user_id,
            post_id: post_id,
            position_ms: position,
            heard_ms: heard,
            finished_at: finished_at
          },
          conflict_target: [:user_id, :post_id],
          on_conflict:
            from(l in Listen,
              update: [
                set: [
                  position_ms: ^position,
                  heard_ms: l.heard_ms + ^heard,
                  finished_at: type(^finished_at, :utc_datetime) |> coalesce(l.finished_at),
                  updated_at: ^now
                ]
              ]
            )
        )

        heard(user_id, heard, :recording)
    end
  end

  @doc "Adds time spent listening today. `kind` is `:recording` or `:room`."
  def heard(user_id, heard_ms, kind) do
    heard = heard_ms |> max(0) |> min(@max_heard_ms)

    if heard > 0 do
      Repo.insert_all(
        "listening_days",
        [%{user_id: Ecto.UUID.dump!(user_id), day: Date.utc_today(), heard_ms: heard}],
        conflict_target: [:user_id, :day],
        on_conflict: [inc: [heard_ms: heard]]
      )

      :telemetry.execute([:khenes, :listening, :heard], %{milliseconds: heard}, %{kind: kind})
    end

    :ok
  end

  defp finished?(%{duration_ms: ms}, position) when is_integer(ms) and ms > 0,
    do: position >= max(ms - @tail_ms, div(ms * 9, 10))

  defp finished?(_post, _position), do: false

  @doc "Where `user_id` stopped in a recording, in milliseconds; 0 if they never started."
  def position(user_id, post_id) do
    Listen
    |> where(user_id: ^user_id, post_id: ^post_id)
    |> select([l], l.position_ms)
    |> Repo.one() || 0
  end

  @doc "Where `user_id` stopped in everything they have not finished, as `%{post_id => position_ms}`."
  def positions(user_id, limit \\ 200) do
    Listen
    |> where([l], l.user_id == ^user_id and l.position_ms > @started_ms)
    |> order_by(desc: :updated_at)
    |> limit(^limit)
    |> select([l], {l.post_id, l.position_ms})
    |> Repo.all()
    |> Map.new()
  end

  @doc "Recordings `user_id` started and has not finished, latest first, as `{post, position_ms}`."
  def in_progress(user_id, limit \\ 3) do
    Listen
    |> where([l], l.user_id == ^user_id and l.position_ms > @started_ms)
    |> order_by(desc: :updated_at)
    |> limit(^limit)
    |> preload(post: [:media, user: :profile])
    |> Repo.all()
    |> Enum.map(&{&1.post, &1.position_ms})
  end

  @doc "Takes a recording off the list of what `user_id` has started."
  def forget(user_id, post_id) do
    Listen
    |> where(user_id: ^user_id, post_id: ^post_id)
    |> Repo.update_all(set: [position_ms: 0])

    :ok
  end

  @doc "How many different people have listened to each of `post_ids`."
  def counts_for(post_ids) do
    Listen
    |> where([l], l.post_id in ^post_ids and l.heard_ms >= @started_ms)
    |> group_by([l], l.post_id)
    |> select([l], {l.post_id, count(l.id)})
    |> Repo.all()
    |> Map.new()
  end
end
