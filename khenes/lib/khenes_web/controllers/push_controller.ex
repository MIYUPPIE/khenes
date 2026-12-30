defmodule KhenesWeb.PushController do
  @moduledoc """
  For the service worker, which runs without a page and without anyone signed in.
  Pages use the dock's own line instead (`KhenesWeb.DockLive`).
  """

  use KhenesWeb, :controller

  alias Khenes.Push

  @doc "The browser gave itself a new address. Only it knows the old one."
  def renew(conn, %{"old" => old, "subscription" => subscription}) do
    case Push.renew(old, subscription) do
      {:ok, _} -> send_resp(conn, 204, "")
      {:error, _} -> send_resp(conn, 404, "")
    end
  end

  def renew(conn, _params), do: send_resp(conn, 400, "")
end
