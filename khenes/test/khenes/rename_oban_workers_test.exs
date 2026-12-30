defmodule Khenes.RenameObanWorkersTest do
  use Khenes.DataCase, async: false

  [{migration, _}] =
    Code.require_file("priv/repo/migrations/20261230000000_rename_oban_workers.exs")

  @migration migration

  test "re-points queued jobs at the renamed workers and leaves others alone" do
    for worker <- ["Agora.Workers.ClipBuilder", "Other.Agora.Worker"] do
      Repo.query!("INSERT INTO oban_jobs (worker, queue, args) VALUES ($1, 'media', '{}')", [
        worker
      ])
    end

    Repo.query!(@migration.rename_sql("Agora", "Khenes"))

    %{rows: rows} = Repo.query!("SELECT worker FROM oban_jobs ORDER BY worker")
    assert rows == [["Khenes.Workers.ClipBuilder"], ["Other.Agora.Worker"]]
    assert Code.ensure_loaded?(Khenes.Workers.ClipBuilder)
  end
end
