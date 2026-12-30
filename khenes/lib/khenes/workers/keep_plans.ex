defmodule Khenes.Workers.KeepPlans do
  @moduledoc """
  Every minute: whatever is due for planned Gatherings (`Khenes.Plans.tick/1`).
  Once a night, with `"tidy"`: forgets the browsers of visitors nothing is
  planned for any more.
  """

  use Oban.Worker, max_attempts: 1

  alias Khenes.{Plans, Push}

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"tidy" => true}}) do
    Push.forget_visitors()
    :ok
  end

  def perform(_job) do
    Plans.tick()
    :ok
  end
end
