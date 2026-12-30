defmodule Khenes.Workers.SendPush do
  @moduledoc """
  Sends one message to up to a hundred browsers at once, see `Khenes.Push`.

  A push service that fails for some of them gets those again a little later, in
  a job of their own: starting the whole batch over would tell the others twice.
  """

  use Oban.Worker, queue: :push, max_attempts: 3

  import Ecto.Query
  require Logger

  alias Khenes.{Push, Repo}
  alias Khenes.Push.Subscription

  @tries 4

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"subscription_ids" => ids, "message" => message} = args}) do
    opts = [ttl: args["ttl"], urgent?: args["urgent"]]
    try = args["try"] || 1

    failed =
      Subscription
      |> where([s], s.id in ^ids)
      |> Repo.all()
      |> Task.async_stream(&{&1.id, Push.deliver(&1, message, opts)},
        max_concurrency: 20,
        timeout: 20_000,
        on_timeout: :kill_task,
        zip_input_on_exit: true
      )
      |> Enum.flat_map(fn
        {:ok, {id, {:error, reason}}} -> [{id, reason}]
        {:exit, {subscription, reason}} -> [{subscription.id, reason}]
        {:ok, _sent_or_gone} -> []
      end)

    again(failed, args, try)
  end

  defp again([], _args, _try), do: :ok

  defp again(failed, args, try) do
    [{_id, reason} | _] = failed
    Logger.warning("#{length(failed)} push messages failed (try #{try}): #{inspect(reason)}")
    wait = 15 * 4 ** (try - 1)

    # Later than it is worth anything is not worth sending.
    if try < @tries and wait < args["ttl"] do
      %{args | "subscription_ids" => Enum.map(failed, &elem(&1, 0))}
      |> Map.merge(%{"try" => try + 1, "ttl" => args["ttl"] - wait})
      |> new(schedule_in: wait)
      |> Oban.insert!()
    end

    :ok
  end
end
