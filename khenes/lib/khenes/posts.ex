defmodule Khenes.Posts do
  @moduledoc """
  Posts (audio, image sets, tidings), reactions, and the feed.

  Audio posts come from two places: a voice tiding recorded in the composer
  (`create_voice_post/3`), and a live Gathering whose recording becomes a
  replay when it ends (`create_audio_post/3`, called by ArchiveGathering).

  Feed delivery is fan-out-on-write: posting broadcasts to every
  clinger's own `feed:<clinger_id>` topic, so a viewer subscribes to
  exactly one topic regardless of how many people they cling to.

  Everything that happens to a post afterwards goes out on `post:<id>`:
  `{:post_engagement, id, counts}` with counts worked out once by whoever
  caused the change, `{:post_changed, id}`, `{:comment_added, comment}`, `{:comment_deleted, comment}`
  and `{:post_deleted, id}`.
  """

  import Ecto.Query

  alias Khenes.Media.Storage, as: AudioStorage
  alias Khenes.Posts.{Comment, Post, PostMedia, Reaction, Storage, VoiceProcessor}
  alias Khenes.{Listening, Notifications, Repo, Social}

  # ── Creating posts ──────────────────────────────────────────────────────

  def create_tiding(user_id, attrs) do
    %Post{}
    |> Post.changeset(Map.merge(attrs, %{"user_id" => user_id, "kind" => :tiding}))
    |> Repo.insert()
    |> after_create()
  end

  def create_image_post(user_id, attrs, image_uploads) when is_list(image_uploads) do
    Ecto.Multi.new()
    |> Ecto.Multi.insert(
      :post,
      Post.changeset(%Post{}, Map.merge(attrs, %{"user_id" => user_id, "kind" => :image_set}))
    )
    |> Ecto.Multi.run(:media, fn repo, %{post: post} ->
      results =
        image_uploads
        |> Enum.with_index()
        |> Enum.map(fn {upload, index} ->
          %PostMedia{}
          |> PostMedia.changeset(%{
            post_id: post.id,
            kind: :image,
            url: upload.url,
            position: index,
            byte_size: upload.byte_size
          })
          |> repo.insert()
        end)

      case Enum.split_with(results, &match?({:ok, _}, &1)) do
        {oks, []} -> {:ok, Enum.map(oks, fn {:ok, m} -> m end)}
        {_, errors} -> {:error, errors}
      end
    end)
    |> Repo.transaction()
    |> case do
      {:ok, %{post: post}} -> after_create({:ok, post})
      {:error, _step, reason, _changes} -> {:error, reason}
    end
  end

  @doc """
  Publishes a voice tiding from the recording a browser made at `src_path`.
  `{:error, :unreadable}` means there was no usable sound in it.
  """
  def create_voice_post(user_id, attrs, src_path) do
    with {:ok, voice} <- VoiceProcessor.process(src_path) do
      try do
        with {:ok, url} <-
               AudioStorage.put(voice.path, "voices/#{Ecto.UUID.generate()}.m4a", "audio/mp4") do
          attrs =
            Map.merge(attrs, %{"duration_ms" => voice.duration_ms, "waveform" => voice.waveform})

          create_audio_post(user_id, attrs, %{url: url, byte_size: voice.byte_size})
        end
      after
        File.rm(voice.path)
      end
    end
  end

  @doc """
  An audio post from an already stored recording: `audio` is
  `%{url: ..., byte_size: ...}`.
  """
  def create_audio_post(user_id, attrs, %{url: url} = audio) do
    post_attrs = Map.merge(attrs, %{"user_id" => user_id, "kind" => :audio})

    Ecto.Multi.new()
    |> Ecto.Multi.insert(:post, Post.changeset(%Post{}, post_attrs))
    |> Ecto.Multi.insert(:media, fn %{post: post} ->
      PostMedia.changeset(%PostMedia{}, %{
        post_id: post.id,
        kind: :audio,
        url: url,
        byte_size: audio[:byte_size]
      })
    end)
    |> Repo.transaction()
    |> case do
      {:ok, %{post: post}} -> after_create({:ok, post})
      {:error, _step, reason, _changes} -> {:error, reason}
    end
  end

  @doc """
  The post that tells the feed about a planned Gathering. It says whatever is true
  of the Gathering when it is looked at: planned, live, over or called off.
  """
  def announce(%{id: gathering_id, user_id: user_id, title: title}) do
    %Post{}
    |> Post.changeset(%{
      user_id: user_id,
      gathering_id: gathering_id,
      kind: :gathering,
      title: title
    })
    |> Repo.insert()
    |> after_create()
  end

  @doc "Has the announcement of a Gathering drawn again wherever it is being read."
  def announcement_changed(gathering_id),
    do: for(id <- announcement_ids(gathering_id), do: broadcast(id, {:post_changed, id}))

  @doc "The post that announced a Gathering, if it was planned and is still there."
  def announcement_ids(gathering_id) do
    Post
    |> where(gathering_id: ^gathering_id, kind: :gathering)
    |> select([p], p.id)
    |> Repo.all()
  end

  defp after_create({:ok, post} = result) do
    fan_out_to_feed(post)
    result
  end

  defp after_create(error), do: error

  # Every clinger's own feed (fan-out-on-write, see moduledoc) plus the
  # author's own — posting something shows up in your own feed live, the
  # same way it will on next load via list_feed_for/2 below.
  defp fan_out_to_feed(post) do
    for id <- [post.user_id | Social.clinger_ids(post.user_id)] do
      Phoenix.PubSub.broadcast(Khenes.PubSub, "feed:#{id}", {:new_post, post.id})
    end
  end

  @doc """
  Draws the waveform of every recording that has none, returning `{id, :ok}` or
  `{id, :unreadable}` for each. For recordings made before waveforms existed.
  """
  def draw_missing_waveforms do
    Post
    |> where([p], p.kind == :audio and is_nil(p.waveform))
    |> preload(:media)
    |> Repo.all()
    |> Enum.map(fn post ->
      with %{url: url} <- Enum.find(post.media, &(&1.kind == :audio)),
           {:ok, bars} <- url |> AudioStorage.readable() |> Khenes.Media.Waveform.bars() do
        {:ok, _} = post |> Ecto.Changeset.change(waveform: bars) |> Repo.update()
        {post.id, :ok}
      else
        _ -> {post.id, :unreadable}
      end
    end)
  end

  @doc """
  Deletes a post and its files. Only its author can; for anyone else the post
  is `{:error, :not_found}`.
  """
  def delete_post(user_id, post_id) do
    case Post |> Repo.get_by(id: post_id, user_id: user_id) |> Repo.preload(:media) do
      nil ->
        {:error, :not_found}

      post ->
        {:ok, _} = Repo.delete(post)

        for media <- post.media do
          if media.kind == :audio,
            do: AudioStorage.delete(media.url),
            else: Storage.delete(media.url)
        end

        broadcast(post.id, {:post_deleted, post.id})
        {:ok, post}
    end
  end

  defp broadcast(post_id, message),
    do: Phoenix.PubSub.broadcast(Khenes.PubSub, "post:#{post_id}", message)

  # ── Reading ──────────────────────────────────────────────────────────────

  # Everything a card shows of the post itself.
  @card [:media, :gathering, user: :profile]

  def get_post!(id), do: Post |> Repo.get!(id) |> Repo.preload(@card)

  @doc "The same for a post that may just have been deleted."
  def get_post(id), do: Post |> Repo.get(id) |> Repo.preload(@card)

  def count_for_user(user_id) do
    Post |> where(user_id: ^user_id) |> Repo.aggregate(:count)
  end

  @doc "Compact list of a single user's own posts, newest first — the profile hub feed."
  def list_for_user(user_id, opts \\ []) do
    limit = Keyword.get(opts, :limit, 50)

    Post
    |> where(user_id: ^user_id)
    |> order_by(desc: :inserted_at, desc: :id)
    |> limit(^limit)
    |> preload(:media)
    |> Repo.all()
  end

  @doc """
  Posts from `user_id` and everyone they cling to (or recent public
  posts if nil, or if `user_id` neither clings to anyone nor has posted
  anything themselves), newest first — the main feed.
  """
  def list_feed_for(user_id, opts \\ []), do: user_id |> feed_source() |> list_feed(opts)

  @doc """
  Whose posts make up `user_id`'s feed: `{:people, ids}`, or `:everyone` for a
  visitor and for someone whose people have not posted anything yet.
  """
  def feed_source(nil), do: :everyone

  def feed_source(user_id) do
    ids = [user_id | Social.clinged_ids(user_id)]
    if Repo.exists?(where(Post, [p], p.user_id in ^ids)), do: {:people, ids}, else: :everyone
  end

  @doc """
  One page of a feed, newest first. Pass the last post of the previous page as
  `:after` to carry on from there; posts published meanwhile do not shift it.
  `:kind` keeps to recordings, photos or tidings.
  """
  def list_feed(source, opts \\ []) do
    Post
    |> from_source(source)
    |> of_kind(opts[:kind])
    |> older_than(opts[:after])
    |> order_by(desc: :inserted_at, desc: :id)
    |> limit(^Keyword.get(opts, :limit, 50))
    |> preload(^@card)
    |> Repo.all()
  end

  defp from_source(query, :everyone), do: query
  defp from_source(query, {:people, ids}), do: where(query, [p], p.user_id in ^ids)

  defp of_kind(query, nil), do: query
  defp of_kind(query, kind), do: where(query, kind: ^kind)

  defp older_than(query, nil), do: query

  defp older_than(query, %{inserted_at: at, id: id}) do
    where(query, [p], p.inserted_at < ^at or (p.inserted_at == ^at and p.id < ^id))
  end

  @doc "The latest recordings of live Gatherings, for when nobody is live."
  def recent_replays(limit \\ 5) do
    Post
    |> where([p], p.kind == :audio and not is_nil(p.gathering_id))
    |> order_by(desc: :inserted_at, desc: :id)
    |> limit(^limit)
    |> preload([:media, user: :profile])
    |> Repo.all()
  end

  @doc "The replay made from a Gathering, if it has been published."
  def replay_of(gathering_id) do
    Post
    |> where(gathering_id: ^gathering_id, kind: :audio)
    |> preload([:media, user: :profile])
    |> Repo.one()
  end

  @doc "Other recordings by the same person, newest first: what to hear next."
  def more_audio_from(%Post{} = post, limit \\ 5) do
    Post
    |> where([p], p.user_id == ^post.user_id and p.kind == :audio and p.id != ^post.id)
    |> order_by(desc: :inserted_at, desc: :id)
    |> limit(^limit)
    |> preload([:media, user: :profile])
    |> Repo.all()
  end

  # ── Reactions ────────────────────────────────────────────────────────────

  def reaction_counts(post_id) do
    Reaction
    |> where(post_id: ^post_id)
    |> group_by([r], r.kind)
    |> select([r], {r.kind, count(r.id)})
    |> Repo.all()
    |> Map.new()
    |> then(&%{heart: Map.get(&1, :heart, 0), torch: Map.get(&1, :torch, 0)})
  end

  @doc """
  Reaction counts + the viewer's own hearted?/torched? flags for every
  post in `post_ids`, in exactly 2 queries regardless of how many posts
  — for rendering a feed of cards without one query pair per card.
  """
  def reaction_summary_for(post_ids, viewer_id) do
    counts =
      Reaction
      |> where([r], r.post_id in ^post_ids)
      |> group_by([r], [r.post_id, r.kind])
      |> select([r], {r.post_id, r.kind, count(r.id)})
      |> Repo.all()
      |> Enum.group_by(fn {post_id, _kind, _count} -> post_id end, fn {_post_id, kind, count} ->
        {kind, count}
      end)

    viewer_reacted =
      if viewer_id do
        Reaction
        |> where([r], r.post_id in ^post_ids and r.user_id == ^viewer_id)
        |> select([r], {r.post_id, r.kind})
        |> Repo.all()
        |> MapSet.new()
      else
        MapSet.new()
      end

    for post_id <- post_ids, into: %{} do
      kinds = Map.get(counts, post_id, [])

      {post_id,
       %{
         heart_count: Keyword.get(kinds, :heart, 0),
         torch_count: Keyword.get(kinds, :torch, 0),
         hearted?: MapSet.member?(viewer_reacted, {post_id, :heart}),
         torched?: MapSet.member?(viewer_reacted, {post_id, :torch})
       }}
    end
  end

  @doc """
  Everything a card needs to know about what people did with a post: reactions,
  comments, and how many listened. For many posts at once.
  """
  def engagement_for(post_ids, viewer_id) do
    comments = comment_counts_for(post_ids)
    listeners = Listening.counts_for(post_ids)

    post_ids
    |> reaction_summary_for(viewer_id)
    |> Map.new(fn {id, summary} ->
      {id,
       Map.merge(summary, %{
         comment_count: comments[id],
         listener_count: Map.get(listeners, id, 0)
       })}
    end)
  end

  defp broadcast_engagement(post_id) do
    %{heart: hearts, torch: torches} = reaction_counts(post_id)
    counts = %{heart_count: hearts, torch_count: torches, comment_count: comment_count(post_id)}
    broadcast(post_id, {:post_engagement, post_id, counts})
  end

  def reacted?(user_id, post_id, kind) do
    Reaction
    |> where(user_id: ^user_id, post_id: ^post_id, kind: ^kind)
    |> Repo.exists?()
  end

  @doc "Adds the reaction if absent, removes it if present. Broadcasts either way."
  def toggle_reaction(user_id, post_id, kind) when kind in [:heart, :torch] do
    if reacted?(user_id, post_id, kind) do
      Reaction
      |> where(user_id: ^user_id, post_id: ^post_id, kind: ^kind)
      |> Repo.delete_all()

      Notifications.withdraw(user_id, :reaction, post_id: post_id, reaction_kind: kind)
    else
      %Reaction{}
      |> Reaction.changeset(%{user_id: user_id, post_id: post_id, kind: kind})
      |> Repo.insert()

      notify_post_owner(post_id, user_id, :reaction, reaction_kind: kind)
    end

    broadcast_engagement(post_id)
    :ok
  end

  # ── Comments ─────────────────────────────────────────────────────────────

  @doc "Adds a comment and broadcasts it on the post's topic (see PostLive.Show)."
  def add_comment(user_id, post_id, body) do
    %Comment{}
    |> Comment.changeset(%{user_id: user_id, post_id: post_id, body: body})
    |> Repo.insert()
    |> case do
      {:ok, comment} ->
        comment = Repo.preload(comment, user: :profile)
        broadcast(post_id, {:comment_added, comment})
        broadcast_engagement(post_id)
        notify_post_owner(post_id, user_id, :comment)
        {:ok, comment}

      error ->
        error
    end
  end

  defp notify_post_owner(post_id, actor_id, type, opts \\ []) do
    case Post |> where(id: ^post_id) |> select([p], p.user_id) |> Repo.one() do
      nil ->
        :ok

      owner_id ->
        Notifications.notify(owner_id, actor_id, type, Keyword.put(opts, :post_id, post_id))
    end
  end

  @doc """
  Comments on a post, latest first. Pass the last one of a page as `:after` for
  the ones before it.
  """
  def list_comments(post_id, opts \\ []) do
    Comment
    |> where(post_id: ^post_id)
    |> older_than(opts[:after])
    |> order_by(desc: :inserted_at, desc: :id)
    |> limit(^Keyword.get(opts, :limit, 50))
    |> preload(user: :profile)
    |> Repo.all()
  end

  @doc """
  Takes a comment away. Whoever wrote it can, and so can the author of the post;
  for anyone else it is `{:error, :not_found}`.
  """
  def delete_comment(user_id, comment_id) do
    Comment
    |> join(:inner, [c], p in assoc(c, :post))
    |> where([c, p], c.id == ^comment_id and (c.user_id == ^user_id or p.user_id == ^user_id))
    |> Repo.one()
    |> case do
      nil ->
        {:error, :not_found}

      comment ->
        Repo.delete(comment, allow_stale: true)
        broadcast(comment.post_id, {:comment_deleted, comment})
        broadcast_engagement(comment.post_id)
        {:ok, comment}
    end
  end

  def comment_count(post_id) do
    Comment |> where(post_id: ^post_id) |> Repo.aggregate(:count)
  end

  @doc """
  Comment counts for every post in `post_ids` in a single query — same
  batching approach as `reaction_summary_for/2`, for rendering a feed of
  cards without one query per card.
  """
  def comment_counts_for(post_ids) do
    counts =
      Comment
      |> where([c], c.post_id in ^post_ids)
      |> group_by([c], c.post_id)
      |> select([c], {c.post_id, count(c.id)})
      |> Repo.all()
      |> Map.new()

    for post_id <- post_ids, into: %{}, do: {post_id, Map.get(counts, post_id, 0)}
  end
end
