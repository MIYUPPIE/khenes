defmodule KhenesWeb.Visitor do
  @moduledoc """
  Who is on the other end of a page, signed in or not, as a room knows them.

  Someone without an account gets a random id in their session, so the same
  person with the room open twice, or in the dock and on the page, is counted
  once. It identifies a browser session and nothing else.
  """

  import Plug.Conn

  @doc "Router plug: gives a new session its id."
  def init(opts), do: opts

  def call(conn, _opts) do
    if get_session(conn, :visitor_id),
      do: conn,
      else: put_session(conn, :visitor_id, Ecto.UUID.generate())
  end

  @doc "The `t:Khenes.Rooms.person/0` for this page."
  def person(%{user: user}, _session) do
    %{
      key: user.id,
      user_id: user.id,
      name: user.profile.display_name,
      avatar_url: user.profile.avatar_url
    }
  end

  def person(nil, session) do
    %{key: "guest:#{session["visitor_id"]}", user_id: nil, name: "Listener", avatar_url: nil}
  end
end
