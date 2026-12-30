defmodule Khenes.Listening.Listen do
  use Ecto.Schema

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "listens" do
    belongs_to :user, Khenes.Accounts.User
    belongs_to :post, Khenes.Posts.Post

    field :position_ms, :integer, default: 0
    field :heard_ms, :integer, default: 0
    field :finished_at, :utc_datetime

    timestamps(type: :utc_datetime)
  end
end
