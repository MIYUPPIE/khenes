defmodule Khenes.Repo.Migrations.PlanGatherings do
  use Ecto.Migration

  def change do
    alter table(:gatherings) do
      # When it starts, for a Gathering that was planned. Null for one that was
      # opened to go live right away.
      add :scheduled_for, :utc_datetime
      # What the host chose: the time on their own clock, and which clock that is.
      # scheduled_for is worked out from these, so that "every Sunday at nine"
      # stays at nine when the clocks change.
      add :local_time, :naive_datetime
      add :time_zone, :string
      add :repeats, :string
      # The first Gathering of a repeating one, shared by all that follow it.
      add :series_id, :binary_id
      add :note, :text
      # When its host opened the studio for it. Until then it is only a plan.
      add :opened_at, :utc_datetime
      # When people were told it was planned, and that it is about to begin.
      add :announced_at, :utc_datetime
      add :reminded_at, :utc_datetime
    end

    create index(:gatherings, [:scheduled_for], where: "status = 'scheduled'")
    # One Gathering of a series can be waiting at a time, however many workers
    # try to plan the next one.
    create unique_index(:gatherings, [:series_id],
             where: "status = 'scheduled' and series_id is not null",
             name: :gatherings_one_waiting_per_series
           )

    # A browser that asked to be told things, also while Khenes is closed. No
    # user: a visitor who wants to be reminded of one Gathering.
    create table(:push_subscriptions, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :user_id, references(:users, type: :binary_id, on_delete: :delete_all)
      add :endpoint, :text, null: false
      add :p256dh, :string, null: false
      add :auth, :string, null: false

      timestamps(type: :utc_datetime)
    end

    create unique_index(:push_subscriptions, [:endpoint])
    create index(:push_subscriptions, [:user_id])

    create table(:gathering_reminders, primary_key: false) do
      add :id, :binary_id, primary_key: true

      add :gathering_id, references(:gatherings, type: :binary_id, on_delete: :delete_all),
        null: false

      add :user_id, references(:users, type: :binary_id, on_delete: :delete_all)

      add :subscription_id,
          references(:push_subscriptions, type: :binary_id, on_delete: :delete_all)

      timestamps(type: :utc_datetime, updated_at: false)
    end

    create unique_index(:gathering_reminders, [:gathering_id, :user_id])
    create unique_index(:gathering_reminders, [:gathering_id, :subscription_id])
    create index(:gathering_reminders, [:user_id])
    create index(:gathering_reminders, [:subscription_id])

    create constraint(:gathering_reminders, :someone,
             check: "num_nonnulls(user_id, subscription_id) = 1"
           )

    alter table(:users) do
      # Which kinds of news may reach someone's phone. The inbox has them all.
      add :push_kinds, {:array, :string}, null: false, default: ["live", "planned", "replies"]
    end

    # A planned Gathering is announced in the feed by a post of its own, and its
    # recording is another post later on.
    drop unique_index(:posts, [:gathering_id])
    create unique_index(:posts, [:gathering_id, :kind])
  end
end
