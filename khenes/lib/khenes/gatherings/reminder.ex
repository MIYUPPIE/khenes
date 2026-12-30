defmodule Khenes.Gatherings.Reminder do
  @moduledoc """
  Someone who wants to be told when a planned Gathering begins: a member, or a
  visitor's browser (see `Khenes.Push`). It is also what "12 going" counts.
  """
  use Ecto.Schema

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "gathering_reminders" do
    belongs_to :gathering, Khenes.Gatherings.Gathering
    belongs_to :user, Khenes.Accounts.User
    belongs_to :subscription, Khenes.Push.Subscription

    timestamps(type: :utc_datetime, updated_at: false)
  end
end
