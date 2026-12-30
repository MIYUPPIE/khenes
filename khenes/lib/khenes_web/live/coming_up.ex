defmodule KhenesWeb.ComingUp do
  @moduledoc """
  Gatherings that are planned, for pages that list them. `follow/3` keeps
  `@coming_up` right by itself, a list of
  `%{gathering: gathering, going: %{count: n, mine?: bool}}`, and answers the
  "Remind me" buttons of the whole page, also those in posts.

  It hears of changes through the same `:rooms_changed` as `KhenesWeb.OnAir`,
  which subscribes; a page that follows both calls that one after this one.
  """

  import Phoenix.Component, only: [assign: 3, update: 3]
  import Phoenix.LiveView

  alias Khenes.{Plans, Posts}

  @doc """
  `source` is what `Khenes.Plans.upcoming/3` takes. Options: `:viewer`, the user
  who is looking or `nil`, and `:limit`.
  """
  def follow(socket, source, opts \\ []) do
    viewer = opts[:viewer]
    limit = Keyword.get(opts, :limit, 10)
    plans = fn -> plans(source, viewer && viewer.id, limit) end

    socket
    |> assign(:coming_up, plans.())
    |> attach_hook(:coming_up, :handle_info, fn
      # OnAir wants to hear it too.
      :rooms_changed, socket -> {:cont, assign(socket, :coming_up, plans.())}
      _message, socket -> {:cont, socket}
    end)
    |> attach_hook(:remind, :handle_event, fn
      "remind", %{"id" => id}, socket -> {:halt, remind(socket, viewer, id)}
      _event, _params, socket -> {:cont, socket}
    end)
  end

  @doc "The same list once."
  def plans(source, user_id, limit) do
    gatherings = Plans.upcoming(source, user_id, limit)
    going = Plans.going(Enum.map(gatherings, & &1.id), user_id)
    for gathering <- gatherings, do: %{gathering: gathering, going: going[gathering.id]}
  end

  defp remind(socket, nil, _id), do: push_navigate(socket, to: "/users/log-in")

  defp remind(socket, viewer, id) do
    with {:ok, id} <- Ecto.UUID.cast(id) do
      Plans.toggle_reminder(id, {:user, viewer.id})
      going = Plans.going([id], viewer.id)[id]

      # The announcement of it may be further down the same page.
      for post_id <- Posts.announcement_ids(id), do: send(self(), {:post_changed, post_id})

      update(socket, :coming_up, fn plans ->
        Enum.map(plans, &if(&1.gathering.id == id, do: %{&1 | going: going}, else: &1))
      end)
    else
      :error -> socket
    end
  end
end
