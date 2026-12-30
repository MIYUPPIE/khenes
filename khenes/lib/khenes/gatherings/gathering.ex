defmodule Khenes.Gatherings.Gathering do
  @moduledoc """
  A live audio room, from before it opens until after it is over.

    * `:scheduled` has not been on the air. With `scheduled_for` it is planned for
      a moment (`Khenes.Plans`), without it its host is about to go live.
    * `:live`, then `:ended`
    * `:cancelled` was planned and called off, `:missed` was planned and its host
      never came
  """
  use Ecto.Schema
  import Ecto.Changeset

  alias Khenes.Gatherings.Clock

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "gatherings" do
    belongs_to :user, Khenes.Accounts.User

    field :title, :string

    field :status, Ecto.Enum,
      values: [:scheduled, :live, :ended, :cancelled, :missed],
      default: :scheduled

    field :stream_key, :string
    field :started_at, :utc_datetime
    field :ended_at, :utc_datetime

    # planned Gatherings only, see Khenes.Plans
    field :scheduled_for, :utc_datetime
    field :local_time, :naive_datetime
    field :time_zone, :string
    field :repeats, Ecto.Enum, values: Clock.repeats()
    field :series_id, :binary_id
    field :note, :string
    field :opened_at, :utc_datetime
    field :announced_at, :utc_datetime
    field :reminded_at, :utc_datetime

    # how it went, kept when the room closes (see Khenes.Rooms.close/1)
    field :listeners, :integer, default: 0
    field :peak_listeners, :integer, default: 0
    field :hearts, :integer, default: 0
    field :torches, :integer, default: 0

    timestamps(type: :utc_datetime)
  end

  def changeset(gathering, attrs) do
    gathering
    |> cast(attrs, [:user_id, :title, :stream_key])
    |> validate_required([:user_id, :title, :stream_key])
    |> validate_length(:title, min: 1, max: 200)
    |> unique_constraint(:stream_key)
  end

  @doc """
  What a host fills in to plan one. `local_time` and `time_zone` are theirs;
  `scheduled_for`, the same moment for everyone, is worked out here.
  """
  def plan_changeset(gathering, attrs, now \\ DateTime.utc_now(:second)) do
    gathering
    |> cast(attrs, [:title, :note, :local_time, :time_zone, :repeats])
    |> update_change(:title, &(&1 && String.trim(&1)))
    |> validate_required([:title], message: "Give it a title")
    |> validate_required([:local_time], message: "Choose a day and a time")
    |> validate_required([:time_zone])
    |> validate_length(:title, max: 200)
    |> validate_length(:note, max: 1000)
    |> put_moment(now)
    |> unique_constraint(:stream_key)
    |> unique_constraint(:series_id, name: :gatherings_one_waiting_per_series)
  end

  defp put_moment(%{valid?: false} = changeset, _now), do: changeset

  defp put_moment(changeset, now) do
    case Clock.to_utc(get_field(changeset, :local_time), get_field(changeset, :time_zone)) do
      {:error, :unknown_zone} ->
        add_error(changeset, :local_time, "We don't know the time zone of this device")

      {:ok, at} ->
        cond do
          # A change to the title only, minutes before it starts.
          at == changeset.data.scheduled_for ->
            changeset

          DateTime.compare(at, now) != :gt ->
            add_error(changeset, :local_time, "That time has passed")

          DateTime.diff(at, now, :day) > 366 ->
            add_error(changeset, :local_time, "Choose a time within a year")

          true ->
            put_change(changeset, :scheduled_for, at)
        end
    end
  end

  @doc "Whether this is one that people can still look forward to."
  def planned?(%{status: :scheduled, scheduled_for: at}), do: at != nil
  def planned?(_gathering), do: false
end
