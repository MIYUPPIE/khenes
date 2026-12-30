defmodule Khenes.Repo.Migrations.RenameObanWorkers do
  use Ecto.Migration

  # Oban stores each job's worker as a module-name string. Jobs queued before
  # the Agora -> Khenes rename would otherwise point at modules that no longer
  # exist, so clip builds and archive passes already in the queue would fail.
  def up, do: execute(rename_sql("Agora", "Khenes"))
  def down, do: execute(rename_sql("Khenes", "Agora"))

  # Public so the test can run the exact statement inside the SQL sandbox.
  def rename_sql(from, to) do
    "UPDATE oban_jobs SET worker = '#{to}.' || substr(worker, #{String.length(from) + 2}) " <>
      "WHERE worker LIKE '#{from}.%'"
  end
end
