defmodule Khenes.Recordings do
  @moduledoc """
  Listener-side recording of a live Gathering.

  The trick: "recording" stores no audio. It stores two integers.

    Record pressed  -> start_seq = current head segment
    Stop pressed    -> end_seq   = current head segment, enqueue ClipBuilder

  The ClipBuilder job then concatenates the already-existing HLS
  segments (stream copy, no re-encode) into a downloadable file. A
  thousand listeners recording simultaneously costs the server nothing
  until they each stop — and each stop is one cheap FFmpeg concat.
  """

  import Ecto.Query
  alias Khenes.Repo
  alias Khenes.Recordings.Recording
  alias Khenes.Media

  def start_recording(user_id, gathering_id) do
    %Recording{}
    |> Recording.changeset(%{
      user_id: user_id,
      gathering_id: gathering_id,
      start_seq: Media.current_sequence(gathering_id),
      status: :recording
    })
    |> Repo.insert()
  end

  @doc "Record-from-the-beginning: same thing with start_seq = 0."
  def record_from_start(user_id, gathering_id) do
    %Recording{}
    |> Recording.changeset(%{
      user_id: user_id,
      gathering_id: gathering_id,
      start_seq: 0,
      status: :recording
    })
    |> Repo.insert()
  end

  def stop_recording(%Recording{status: :recording} = recording) do
    recording
    |> Recording.changeset(%{
      end_seq: Media.current_sequence(recording.gathering_id),
      status: :processing
    })
    |> Repo.update()
    |> case do
      {:ok, recording} ->
        {:ok, _job} =
          %{recording_id: recording.id}
          |> Khenes.Workers.ClipBuilder.new()
          |> Oban.insert()

        {:ok, recording}

      error ->
        error
    end
  end

  def get!(id), do: Repo.get!(Recording, id)

  @doc """
  The latest copy `user_id` made of a Gathering, however far it has got: still
  recording, being prepared, or ready to download. One that failed is left out.
  """
  def latest_for(user_id, gathering_id) do
    Recording
    |> where([r], r.user_id == ^user_id and r.gathering_id == ^gathering_id)
    |> where([r], r.status != :failed)
    |> order_by(desc: :inserted_at, desc: :start_seq)
    |> limit(1)
    |> Repo.one()
  end

  @doc """
  The room has ended, so every copy still being made ends with it. Otherwise
  whoever never pressed Stop would never get theirs.
  """
  def finish_all(gathering_id) do
    Recording
    |> where(gathering_id: ^gathering_id, status: :recording)
    |> Repo.all()
    |> Enum.each(&stop_recording/1)
  end
end
