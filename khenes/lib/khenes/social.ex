defmodule Khenes.Social do
  @moduledoc """
  The follow graph: Clings (following), Clingers (followers).

  Counts are always two indexed queries, never stored columns — they
  drift otherwise. Real-time updates work the same way: a cling/uncling
  broadcasts "something changed for this user", and subscribers re-query
  rather than trust a payload that could already be stale by the time a
  second event lands.
  """

  import Ecto.Query

  alias Khenes.Notifications
  alias Khenes.Social.Cling
  alias Khenes.Repo

  @doc "People who follow this user."
  def clinger_count(user_id) do
    Cling |> where(clinged_id: ^user_id) |> Repo.aggregate(:count)
  end

  @doc "People this user follows."
  def cling_count(user_id) do
    Cling |> where(clinger_id: ^user_id) |> Repo.aggregate(:count)
  end

  @doc "How many people started following this user since `at`."
  def clinger_count_since(user_id, at) do
    Cling
    |> where([c], c.clinged_id == ^user_id and c.inserted_at >= ^at)
    |> Repo.aggregate(:count)
  end

  @doc "IDs of people who follow this user — used to fan out new posts."
  def clinger_ids(user_id) do
    Cling |> where(clinged_id: ^user_id) |> select([c], c.clinger_id) |> Repo.all()
  end

  @doc "IDs of people this user follows — the feed is drawn from these."
  def clinged_ids(user_id) do
    Cling |> where(clinger_id: ^user_id) |> select([c], c.clinged_id) |> Repo.all()
  end

  def clinging?(clinger_id, clinged_id) do
    Cling
    |> where(clinger_id: ^clinger_id, clinged_id: ^clinged_id)
    |> Repo.exists?()
  end

  @doc """
  People who follow `user_id`, newest first, with their profile
  preloaded — the "Clingers" tab on the follow-list page.
  """
  def list_clingers(user_id, opts \\ []) do
    limit = Keyword.get(opts, :limit, 200)

    Cling
    |> where(clinged_id: ^user_id)
    |> order_by(desc: :inserted_at)
    |> limit(^limit)
    |> preload(clinger: :profile)
    |> Repo.all()
    |> Enum.map(& &1.clinger)
  end

  @doc """
  People `user_id` follows, newest first, with their profile preloaded
  — the "Clings" tab on the follow-list page.
  """
  def list_clings(user_id, opts \\ []) do
    limit = Keyword.get(opts, :limit, 200)

    Cling
    |> where(clinger_id: ^user_id)
    |> order_by(desc: :inserted_at)
    |> limit(^limit)
    |> preload(clinged: :profile)
    |> Repo.all()
    |> Enum.map(& &1.clinged)
  end

  @doc """
  The subset of `user_ids` that `viewer_id` clings to, as a `MapSet` —
  one query for a whole list of rows instead of one per row. `nil`
  viewer (not signed in) always yields an empty set.
  """
  def clinging_set(viewer_id, user_ids)
  def clinging_set(nil, _user_ids), do: MapSet.new()
  def clinging_set(_viewer_id, []), do: MapSet.new()

  def clinging_set(viewer_id, user_ids) do
    Cling
    |> where([c], c.clinger_id == ^viewer_id and c.clinged_id in ^user_ids)
    |> select([c], c.clinged_id)
    |> Repo.all()
    |> MapSet.new()
  end

  @doc """
  People `user_id` does not cling to yet but might want to, as
  `%{user: user, mutuals: n}`: first those their own people cling to, then
  whoever has been posting lately. `nil` (a visitor) gets the most active.
  """
  def suggest_for(user_id, limit \\ 5) do
    mine = if user_id, do: clinged_ids(user_id), else: []
    known = if user_id, do: [user_id | mine], else: []

    mutuals =
      from c in Cling,
        where: c.clinger_id in ^mine,
        group_by: c.clinged_id,
        select: %{user_id: c.clinged_id, count: count(c.id)}

    recent =
      from p in Khenes.Posts.Post,
        where: p.inserted_at > ago(30, "day"),
        group_by: p.user_id,
        select: %{user_id: p.user_id, count: count(p.id)}

    from(u in Khenes.Accounts.User,
      join: p in assoc(u, :profile),
      left_join: m in subquery(mutuals),
      on: m.user_id == u.id,
      left_join: r in subquery(recent),
      on: r.user_id == u.id,
      where: u.id not in ^known and (not is_nil(m.count) or not is_nil(r.count)),
      order_by: [desc: coalesce(m.count, 0), desc: coalesce(r.count, 0), asc: u.id],
      limit: ^limit,
      preload: [profile: p],
      select: %{user: u, mutuals: coalesce(m.count, 0)}
    )
    |> Repo.all()
  end

  def cling(clinger_id, clinged_id) do
    %Cling{}
    |> Cling.changeset(%{clinger_id: clinger_id, clinged_id: clinged_id})
    |> Repo.insert()
    |> case do
      {:ok, cling} ->
        broadcast_stats(clinger_id)
        broadcast_stats(clinged_id)
        Notifications.notify(clinged_id, clinger_id, :cling)
        {:ok, cling}

      error ->
        error
    end
  end

  def uncling(clinger_id, clinged_id) do
    Cling
    |> where(clinger_id: ^clinger_id, clinged_id: ^clinged_id)
    |> Repo.delete_all()
    |> case do
      {1, _} ->
        broadcast_stats(clinger_id)
        broadcast_stats(clinged_id)
        :ok

      {0, _} ->
        {:error, :not_found}
    end
  end

  @doc "What the Cling button does: clings, or lets go. Returns whether they cling now."
  def toggle_cling(clinger_id, clinged_id) do
    if clinging?(clinger_id, clinged_id),
      do: uncling(clinger_id, clinged_id),
      else: cling(clinger_id, clinged_id)

    clinging?(clinger_id, clinged_id)
  end

  defp broadcast_stats(user_id) do
    Phoenix.PubSub.broadcast(Khenes.PubSub, "user:#{user_id}:stats", {:stats_updated, user_id})
  end
end
