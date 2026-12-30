defmodule Khenes.Repo.Migrations.CreateListens do
  use Ecto.Migration

  # One row per person per recording: where they stopped, how much they have
  # heard in all, and when they first reached the end.
  def change do
    create table(:listens, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :user_id, references(:users, type: :binary_id, on_delete: :delete_all), null: false
      add :post_id, references(:posts, type: :binary_id, on_delete: :delete_all), null: false
      add :position_ms, :integer, null: false, default: 0
      add :heard_ms, :bigint, null: false, default: 0
      add :finished_at, :utc_datetime

      timestamps(type: :utc_datetime)
    end

    create unique_index(:listens, [:user_id, :post_id])
    create index(:listens, [:user_id, :updated_at])
    create index(:listens, [:post_id])

    # Listening per person per day, recordings and live rooms together: the
    # numbers `mix khenes.engagement` reports.
    create table(:listening_days, primary_key: false) do
      add :user_id, references(:users, type: :binary_id, on_delete: :delete_all),
        primary_key: true

      add :day, :date, primary_key: true
      add :heard_ms, :bigint, null: false, default: 0
    end
  end
end
