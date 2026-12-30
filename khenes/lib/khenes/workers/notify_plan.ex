defmodule Khenes.Workers.NotifyPlan do
  @moduledoc """
  Tells people about a planned Gathering, in the app and on their phones:

    * `"planned"`: everyone who clings to the host
    * `"soon"`: whoever asked to be reminded, and the host, who has to open the
      studio
    * `"moved"` and `"called_off"`: whoever asked to be reminded

  What is no longer true by the time this runs is not said.
  """

  use Oban.Worker, queue: :default, max_attempts: 3

  alias Khenes.{Gatherings, Notifications, Plans, Push, Repo}
  alias Khenes.Gatherings.Gathering

  @inbox %{
    "planned" => :gathering_planned,
    "soon" => :gathering_soon,
    "moved" => :gathering_moved,
    "called_off" => :gathering_cancelled
  }

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"gathering_id" => id, "news" => news}}) do
    gathering = Gatherings.get!(id)

    if still_true?(news, gathering) do
      {:ok, written} = Repo.transaction(fn -> tell(news, gathering) end)
      Notifications.announce(written)
    end

    :ok
  end

  defp still_true?("called_off", gathering), do: gathering.status == :cancelled
  defp still_true?(_news, gathering), do: Gathering.planned?(gathering)

  defp tell("planned", gathering) do
    people = Plans.audience(gathering)

    if Plans.may_ring?(gathering),
      do: Push.to_users(people, "planned", message("planned", gathering), ttl: left(gathering))

    inbox("planned", people, gathering)
  end

  defp tell(news, gathering) do
    people = List.delete(Plans.reminded_ids(gathering.id), gathering.user_id)
    message = message(news, gathering)
    opts = [ttl: if(news == "soon", do: 30 * 60, else: 86_400), urgent?: news == "soon"]

    Push.to_users(people, :asked, message, opts)
    Push.to_visitors(gathering.id, message, opts)

    if news == "soon", do: Push.to_users([gathering.user_id], :asked, for_host(gathering), opts)
    inbox(news, people, gathering)
  end

  defp inbox(news, people, gathering),
    do: Notifications.write_many(people, gathering.user_id, @inbox[news], gathering.id)

  # Nobody needs to hear on Monday what was planned for Sunday.
  defp left(gathering),
    do: gathering.scheduled_for |> DateTime.diff(DateTime.utc_now()) |> max(60) |> min(7 * 86_400)

  defp message(news, gathering) do
    host = gathering.user.profile.display_name
    title = gathering.title

    {head, body} =
      case news do
        "planned" -> {"#{host} is going live {when}", title}
        "soon" -> {"#{title} starts at {time}", "#{host} is about to go live. Come in early."}
        "moved" -> {"#{title} was moved", "#{host} goes live {when} instead."}
        "called_off" -> {"#{title} is off", "#{host} called it off."}
      end

    %{
      "title" => head,
      "body" => body,
      "at" => DateTime.to_iso8601(gathering.scheduled_for),
      "path" => "/gatherings/#{gathering.id}",
      # What comes later about the same Gathering takes the place of this.
      "tag" => "gathering:#{gathering.id}",
      "icon" => gathering.user.profile.avatar_url
    }
  end

  defp for_host(gathering) do
    going = Plans.going([gathering.id], nil)[gathering.id].count

    %{
      "title" => "#{gathering.title} starts at {time}",
      "body" =>
        if(going > 0,
          do:
            "#{going} #{if going == 1, do: "person is", else: "people are"} waiting for you. Check your sound now.",
          else: "Open the studio and check your sound now."
        ),
      "at" => DateTime.to_iso8601(gathering.scheduled_for),
      "path" => "/gatherings/new?plan=#{gathering.id}",
      "tag" => "gathering:#{gathering.id}",
      "action" => "Open the studio"
    }
  end
end
