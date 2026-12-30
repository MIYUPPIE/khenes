defmodule Khenes.Workers.EndAbandonedRooms do
  @moduledoc """
  Every minute: ends the rooms that a server took down with it. Without this
  they would say "live" for good, and what was said in them would never become a
  recording. See `Khenes.Media.GatheringPipeline.end_if_abandoned/1`.
  """

  use Oban.Worker, max_attempts: 1

  require Logger

  alias Khenes.Gatherings
  alias Khenes.Media.GatheringPipeline

  @impl Oban.Worker
  def perform(_job) do
    for {id, last_heard} <- Gatherings.list_silent(),
        GatheringPipeline.end_if_abandoned(%{id: id, status: :live}) do
      Logger.warning("Gathering #{id} was left on the air since #{last_heard}, and is ended now")
    end

    :ok
  end
end
