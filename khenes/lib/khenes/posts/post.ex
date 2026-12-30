defmodule Khenes.Posts.Post do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "posts" do
    belongs_to :user, Khenes.Accounts.User
    # on a replay (:audio), the live Gathering it was made from; on an
    # announcement (:gathering), the planned one it is about
    belongs_to :gathering, Khenes.Gatherings.Gathering

    has_many :media, Khenes.Posts.PostMedia,
      foreign_key: :post_id,
      preload_order: [asc: :position]

    has_many :reactions, Khenes.Posts.Reaction
    has_many :comments, Khenes.Posts.Comment

    field :kind, Ecto.Enum, values: [:audio, :image_set, :tiding, :gathering]
    field :title, :string
    field :body, :string
    field :duration_ms, :integer
    field :waveform, {:array, :integer}

    timestamps(type: :utc_datetime_usec)
  end

  def changeset(post, attrs) do
    post
    |> cast(attrs, [:user_id, :gathering_id, :kind, :title, :body, :duration_ms, :waveform])
    |> validate_required([:user_id, :kind])
    |> validate_length(:title, max: 200)
    |> validate_length(:body, max: 5_000)
    |> validate_by_kind()
    |> unique_constraint(:gathering_id, name: :posts_gathering_id_kind_index)
  end

  defp validate_by_kind(changeset) do
    case get_field(changeset, :kind) do
      :tiding -> validate_required(changeset, [:body])
      _ -> changeset
    end
  end
end
