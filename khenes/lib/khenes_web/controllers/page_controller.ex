defmodule KhenesWeb.PageController do
  use KhenesWeb, :controller

  alias Khenes.Posts
  alias KhenesWeb.OnAir

  @doc """
  The front door. Members go straight to their feed. Everyone else sees what
  Khenes is, and can hear it, before being asked for anything.
  """
  def home(conn, _params) do
    if conn.assigns[:current_scope] do
      redirect(conn, to: ~p"/feed")
    else
      render(conn, :home,
        rooms: Enum.take(OnAir.rooms(), 3),
        recordings: Posts.list_feed(:everyone, kind: :audio, limit: 3)
      )
    end
  end
end
