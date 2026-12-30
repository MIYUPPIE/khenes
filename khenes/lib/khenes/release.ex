defmodule Khenes.Release do
  @moduledoc """
  Used for executing DB release tasks when run in production without Mix
  installed.
  """
  @app :khenes

  def migrate do
    load_app()

    for repo <- repos() do
      {:ok, _, _} = Ecto.Migrator.with_repo(repo, &Ecto.Migrator.run(&1, :up, all: true))
    end
  end

  def rollback(repo, version) do
    load_app()
    {:ok, _, _} = Ecto.Migrator.with_repo(repo, &Ecto.Migrator.run(&1, :down, to: version))
  end

  @doc "Prints the engagement numbers for the last `days` days (see Khenes.Engagement)."
  def engagement(days \\ 7) do
    load_app()

    {:ok, _, _} =
      Ecto.Migrator.with_repo(Khenes.Repo, fn _repo ->
        IO.puts(Khenes.Engagement.report(days))
      end)
  end

  @doc """
  Draws waveforms for recordings published before they had one. Safe to run
  again; a recording that cannot be read is skipped and named.
  """
  def draw_waveforms do
    load_app()

    {:ok, _, _} =
      Ecto.Migrator.with_repo(Khenes.Repo, fn _repo ->
        for {id, result} <- Khenes.Posts.draw_missing_waveforms(),
            do: IO.puts("#{id} #{result}")
      end)
  end

  defp repos do
    Application.fetch_env!(@app, :ecto_repos)
  end

  defp load_app do
    # Many platforms require SSL when connecting to the database
    Application.ensure_all_started(:ssl)
    Application.ensure_loaded(@app)
  end
end
