defmodule Khenes.Workers.NotifyGatheringLive do
  @moduledoc """
  The growth loop: when a Gathering goes live, everyone who clings to its host,
  and everyone who asked to be reminded of it, is told "X is live now". In the
  app wherever they are in it, and on their phones when it is closed
  (`Khenes.Push`).
  """

  use Oban.Worker, queue: :default, max_attempts: 3

  alias Khenes.{Gatherings, Notifications, Plans, Push, Repo, Social}

  # A phone that comes back within the hour probably still finds it going.
  @worth_s 60 * 60

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"gathering_id" => gathering_id}}) do
    gathering = Gatherings.get!(gathering_id)
    # The host does not need telling, also if they pressed their own reminder.
    asked = gathering_id |> Plans.reminded_ids() |> List.delete(gathering.user_id)
    clingers = Social.clinger_ids(gathering.user_id) -- asked
    people = asked ++ clingers
    host = gathering.user.profile

    message = %{
      "title" => "#{host.display_name} is live",
      "body" => gathering.title,
      "path" => "/gatherings/#{gathering.id}",
      "tag" => "gathering:#{gathering.id}",
      "icon" => host.avatar_url,
      "action" => "Listen"
    }

    opts = [ttl: @worth_s, urgent?: true]

    # All of it or none, so that trying again tells nobody twice.
    {:ok, written} =
      Repo.transaction(fn ->
        Push.to_users(asked, :asked, message, opts)
        Push.to_users(clingers, "live", message, opts)
        Push.to_visitors(gathering.id, message, opts)
        Notifications.write_many(people, gathering.user_id, :gathering_live, gathering.id)
      end)

    Notifications.announce(written)

    for id <- people do
      Phoenix.PubSub.broadcast(
        Khenes.PubSub,
        "user:#{id}:notifications",
        {:gathering_live_notification, gathering.id, host.display_name, gathering.title}
      )
    end

    :ok
  end
end
