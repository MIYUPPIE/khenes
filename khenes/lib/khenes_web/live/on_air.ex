defmodule KhenesWeb.OnAir do
  @moduledoc """
  The rooms that are live now, for pages that list them. `follow/2` keeps
  `@on_air` right by itself: a list of `%{gathering: gathering, count: n}`.

  Rooms coming and going are announced. How many people are in each is asked
  every ten seconds, because following every room for that alone would bring all
  of their chat along too.
  """

  import Phoenix.Component, only: [assign: 3]
  import Phoenix.LiveView

  alias Khenes.{Gatherings, Rooms}

  @every_ms 10_000

  @doc "`first` are the ids of the people whose rooms should be at the top."
  def follow(socket, first \\ []) do
    if connected?(socket) do
      Phoenix.PubSub.subscribe(Khenes.PubSub, "gatherings")
      Process.send_after(self(), :count_rooms, @every_ms)
    end

    socket
    |> assign(:on_air, rooms(first))
    |> attach_hook(:on_air, :handle_info, fn
      :rooms_changed, socket ->
        {:halt, assign(socket, :on_air, rooms(first))}

      :count_rooms, socket ->
        Process.send_after(self(), :count_rooms, @every_ms)
        {:halt, assign(socket, :on_air, Enum.map(socket.assigns.on_air, &count(&1.gathering)))}

      _message, socket ->
        {:cont, socket}
    end)
  end

  @doc "The same list once, for a page that does not follow it."
  def rooms(first \\ []) do
    Gatherings.list_live()
    |> Enum.map(&count/1)
    |> Enum.sort_by(&(&1.gathering.user_id not in first))
  end

  defp count(gathering), do: %{gathering: gathering, count: Rooms.peek(gathering.id).count}
end
