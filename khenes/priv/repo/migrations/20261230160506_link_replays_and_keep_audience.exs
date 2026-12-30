defmodule Khenes.Repo.Migrations.LinkReplaysAndKeepAudience do
  use Ecto.Migration

  def change do
    # Which Gathering a replay came from, so a room that has ended can offer its
    # recording and the recording can show its transcript. Unique, so a retried
    # archive job cannot publish the same replay twice.
    alter table(:posts) do
      add :gathering_id, references(:gatherings, type: :binary_id, on_delete: :nilify_all)
    end

    create unique_index(:posts, [:gathering_id])
    # The feed pages by (inserted_at, id).
    create index(:posts, [:inserted_at, :id])

    # How a Gathering went, kept when the room closes.
    alter table(:gatherings) do
      add :listeners, :integer, null: false, default: 0
      add :peak_listeners, :integer, null: false, default: 0
      add :hearts, :integer, null: false, default: 0
      add :torches, :integer, null: false, default: 0
    end
  end
end
