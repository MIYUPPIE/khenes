defmodule Khenes.Repo.Migrations.KeepMicrosecondsForPostsCommentsNotifications do
  use Ecto.Migration

  # Two comments in the same second had the same time and random ids, so a
  # conversation could come back in the wrong order. Making the columns finer
  # does not rewrite the tables.
  @columns [
    {:posts, :inserted_at},
    {:posts, :updated_at},
    {:comments, :inserted_at},
    {:notifications, :inserted_at}
  ]

  def up, do: change_to(:utc_datetime_usec)
  def down, do: change_to(:utc_datetime)

  defp change_to(type) do
    for {table, column} <- @columns do
      alter table(table) do
        modify column, type
      end
    end
  end
end
