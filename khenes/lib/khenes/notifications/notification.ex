defmodule Khenes.Notifications.Notification do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "notifications" do
    belongs_to :recipient, Khenes.Accounts.User
    belongs_to :actor, Khenes.Accounts.User
    belongs_to :post, Khenes.Posts.Post
    belongs_to :gathering, Khenes.Gatherings.Gathering

    field :type, Ecto.Enum,
      values: [
        :cling,
        :comment,
        :reaction,
        :gathering_live,
        :transcript_ready,
        # about a planned Gathering: it was planned, is about to begin, was moved,
        # was called off
        :gathering_planned,
        :gathering_soon,
        :gathering_moved,
        :gathering_cancelled
      ]

    field :reaction_kind, Ecto.Enum, values: [:heart, :torch]
    field :read_at, :utc_datetime

    timestamps(type: :utc_datetime_usec, updated_at: false)
  end

  def changeset(notification, attrs) do
    notification
    |> cast(attrs, [
      :recipient_id,
      :actor_id,
      :post_id,
      :gathering_id,
      :type,
      :reaction_kind,
      :read_at
    ])
    |> validate_required([:recipient_id, :type])
  end
end
