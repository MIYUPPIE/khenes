defmodule Mix.Tasks.Khenes.Engagement do
  @shortdoc "Prints how much people listen, come back and answer each other"
  @moduledoc """
  Prints the numbers from `Khenes.Engagement` for the last N days (default 7).

      mix khenes.engagement 30
  """
  use Mix.Task

  @requirements ["app.config"]

  @impl true
  def run(args) do
    days = args |> List.first("7") |> String.to_integer()

    {:ok, _, _} =
      Ecto.Migrator.with_repo(Khenes.Repo, fn _repo ->
        Mix.shell().info(Khenes.Engagement.report(days))
      end)
  end
end
