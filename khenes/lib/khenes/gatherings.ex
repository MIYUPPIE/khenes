defmodule Khenes.Gatherings do
  @moduledoc """
  Live Gatherings: the audio broadcast lifecycle (scheduled -> live ->
  ended). The media pipeline itself lives in `Khenes.Media.*` — this
  context only owns the row: who's broadcasting, under what stream key,
  and what state they're in.

  `:rooms_changed` goes out on the topic `"gatherings"` when a room goes live,
  ends, is renamed, or is planned, moved or called off (`Khenes.Plans`), for the
  pages that list them.
  """

  import Ecto.Query

  alias Khenes.Gatherings.Gathering
  alias Khenes.Media.GatheringSegment
  alias Khenes.{Posts, Repo, Rooms}

  # A broadcasting room writes a segment every 4 seconds. One that has been
  # silent this long lost its encoder without saying goodbye.
  @silent_after_s 60

  def get!(id), do: Repo.get!(Gathering, id) |> Repo.preload(user: :profile)

  @doc "The Gathering with this id, or `nil`, also when it is not an id at all."
  def get(id) do
    with {:ok, id} <- Ecto.UUID.cast(id), do: Repo.get(Gathering, id), else: (:error -> nil)
  end

  def get_by_stream_key(stream_key), do: Repo.get_by(Gathering, stream_key: stream_key)

  @doc """
  A user's most recent in-progress (`:scheduled` or `:live`) Gathering,
  if any. One that is planned counts from when they open its studio.

  Lets `KhenesWeb.GatheringLive.New` resume a broadcaster straight back
  into their existing Studio session (ingest URL, effects, chat,
  transcript) on mount, instead of only ever offering a blank "create"
  form. Without this, refreshing the tab (or closing and reopening it)
  after pointing OBS at the ingest URL would stay silently connected
  server-side while the broadcaster lost every control over it — and
  submitting the create form again would mint a second, unrelated
  Gathering with its own stream key rather than resuming the first.
  """
  def get_active_for_user(user_id) do
    Gathering
    |> where([g], g.user_id == ^user_id and g.status in [:scheduled, :live])
    |> where([g], g.status == :live or is_nil(g.scheduled_for) or not is_nil(g.opened_at))
    |> order_by([g], desc: g.status == :live, desc: coalesce(g.opened_at, g.inserted_at))
    |> limit(1)
    |> Repo.one()
  end

  @doc "Creates a scheduled Gathering with a fresh, unguessable stream key."
  def create_gathering(user_id, attrs) do
    %Gathering{}
    |> Gathering.changeset(
      Map.merge(attrs, %{"user_id" => user_id, "stream_key" => new_stream_key()})
    )
    |> Repo.insert()
  end

  @doc "A stream key nobody can guess."
  def new_stream_key, do: :crypto.strong_rand_bytes(24) |> Base.url_encode64(padding: false)

  @doc "Flips a Gathering live. Called by GatheringPipeline when the encoder connects."
  def mark_live!(gathering_id) do
    now = DateTime.utc_now(:second)

    {1, _} =
      Gathering
      |> where(id: ^gathering_id)
      |> Repo.update_all(set: [status: :live, started_at: now])

    changed(gathering_id)
  end

  @doc "Tells the pages that list rooms, and the post that announced this one."
  def changed(gathering_id) do
    Phoenix.PubSub.broadcast(Khenes.PubSub, "gatherings", :rooms_changed)
    Posts.announcement_changed(gathering_id)
    :ok
  end

  @doc """
  Flips a Gathering ended and keeps what the room added up to (see
  `keep_tally/2`). Called when the encoder disconnects.

  Only the first call does anything. For any other the answer is
  `:already_ended`, so whatever follows from an ending happens once.
  """
  def mark_ended!(gathering_id, ended_at \\ DateTime.utc_now(:second)) do
    tally = Rooms.close(gathering_id)

    Gathering
    |> where([g], g.id == ^gathering_id and g.status != :ended)
    |> at_least(tally)
    |> Repo.update_all(set: [status: :ended, ended_at: ended_at])
    |> case do
      {1, _} -> changed(gathering_id)
      {0, _} -> :already_ended
    end
  end

  @doc """
  Writes down what a live room has added up to so far: listeners, the most at
  once, and reactions. The room itself only remembers; this is what is left of it
  when the server goes down. A count never drops, because a room that was opened
  again after that starts from nothing.
  """
  def keep_tally(gathering_id, tally) do
    Gathering |> where(id: ^gathering_id) |> at_least(tally) |> Repo.update_all([])
    :ok
  end

  defp at_least(query, tally) do
    from g in query,
      update: [
        set: [
          listeners: fragment("greatest(?, ?)", g.listeners, ^tally.listeners),
          peak_listeners: fragment("greatest(?, ?)", g.peak_listeners, ^tally.peak_listeners),
          hearts: fragment("greatest(?, ?)", g.hearts, ^tally.hearts),
          torches: fragment("greatest(?, ?)", g.torches, ^tally.torches)
        ]
      ]
  end

  @doc "The RTMP ingest URL a broadcaster points OBS/their encoder at."
  def ingest_url(%Gathering{stream_key: stream_key}) do
    "#{server_url()}/#{stream_key}"
  end

  @doc """
  The RTMP "Server" value for encoders (OBS, Streamlabs) that split ingest
  into a Server field and a separate Stream Key field, rather than taking
  one combined URL.

  This must never include the stream key. OBS's "Custom..." RTMP service
  type only has two fields, and if a broadcaster pastes the full
  `ingest_url/1` (key included) into "Server" and leaves "Stream Key"
  blank, OBS sends everything after the host as the RTMP `app` (here,
  `"live/<key>"`) and publishes with an empty stream key — which
  `RTMPEndpoint.handle_new_client/3` correctly rejects as unknown, but
  looks to the broadcaster like a mysteriously failing connection. Handing
  out the two pieces separately, alongside the combined URL for encoders
  that only take one field, heads that off.
  """
  def server_url do
    host = Application.get_env(:khenes, :rtmp_host, "localhost")
    "rtmp://#{host}:#{rtmp_port()}/live"
  end

  @doc """
  The RTMP URL used by `Khenes.Media.BrowserBroadcastBridge`'s ffmpeg
  process — always 127.0.0.1, never the public host, because that
  process runs on the same box as `Membrane.RTMPServer` and reaches it
  over loopback rather than the public network.
  """
  def local_ingest_url(%Gathering{stream_key: stream_key}) do
    "rtmp://127.0.0.1:#{rtmp_port()}/live/#{stream_key}"
  end

  defp rtmp_port, do: Application.get_env(:khenes, :rtmp_port, 1935)

  @doc """
  The playlist a listener's player loads: the last few minutes, see
  `Khenes.Media.LivePlaylist`.
  """
  def manifest_url(%Gathering{id: id}), do: "/media/gatherings/#{id}/live.m3u8"

  @doc """
  Gatherings on air right now, newest-started first. A room whose server went
  down stays marked live until `Khenes.Workers.EndAbandonedRooms` gets to it, so
  rooms that have gone silent are left out.
  """
  def list_live do
    with_last_heard()
    |> where([g, s], coalesce(s.at, g.started_at) >= ^silent_since())
    |> order_by([g], desc: g.started_at)
    |> preload(user: :profile)
    |> Repo.all()
  end

  @doc "The rest of the rooms marked live: `{id, when_last_heard}` of the silent ones."
  def list_silent do
    with_last_heard()
    |> where([g, s], coalesce(s.at, g.started_at) < ^silent_since())
    |> select([g, s], {g.id, type(coalesce(s.at, g.started_at), :utc_datetime)})
    |> Repo.all()
  end

  @doc "When a room marked live last made a sound, or began if it never did."
  def last_heard(gathering_id) do
    with_last_heard()
    |> where([g], g.id == ^gathering_id)
    |> select([g, s], type(coalesce(s.at, g.started_at), :utc_datetime))
    |> Repo.one()
  end

  defp silent_since, do: DateTime.add(DateTime.utc_now(:second), -@silent_after_s)

  defp with_last_heard do
    last_segment =
      from s in GatheringSegment,
        where: s.gathering_id == parent_as(:room).id,
        order_by: [desc: s.sequence],
        limit: 1,
        select: %{at: s.inserted_at}

    from g in Gathering,
      as: :room,
      left_lateral_join: s in subquery(last_segment),
      on: true,
      where: g.status == :live
  end

  @doc "How many Gatherings someone has opened. Plans count once they happen."
  def count_for_user(user_id) do
    Gathering
    |> where([g], g.user_id == ^user_id and (is_nil(g.scheduled_for) or not is_nil(g.started_at)))
    |> Repo.aggregate(:count)
  end

  @doc "The Gatherings `user_id` has held, latest first."
  def history(user_id, limit \\ 3) do
    Gathering
    |> where([g], g.user_id == ^user_id and g.status == :ended and not is_nil(g.started_at))
    |> order_by(desc: :started_at)
    |> limit(^limit)
    |> Repo.all()
  end

  @doc "Changes the title, also while live."
  def rename(%Gathering{} = gathering, title) do
    with {:ok, gathering} <- gathering |> Gathering.changeset(%{title: title}) |> Repo.update() do
      Phoenix.PubSub.broadcast(
        Khenes.PubSub,
        "gathering:#{gathering.id}",
        {:gathering_renamed, gathering.title}
      )

      changed(gathering.id)
      {:ok, gathering}
    end
  end

  @doc """
  Throws away a room that was opened and never used. One that has gone live is
  ended, not discarded: `{:error, :used}`. One that was planned has been
  announced, and is not thrown away either: see `Khenes.Plans.close_studio/1`.
  """
  def discard(%Gathering{id: id}) do
    Gathering
    |> where([g], g.id == ^id and g.status == :scheduled and is_nil(g.scheduled_for))
    |> Repo.delete_all()
    |> case do
      {1, _} -> :ok
      {0, _} -> {:error, :used}
    end
  end
end
