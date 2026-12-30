defmodule KhenesWeb.ErrorHTML do
  @moduledoc """
  This module is invoked by your endpoint in case of errors on HTML requests.

  See config/config.exs.
  """
  use KhenesWeb, :html

  embed_templates "error_html/*"

  # 404 and 500 have templates. Every other status renders as plain text,
  # for example "Forbidden".
  def render(template, _assigns) do
    Phoenix.Controller.status_message_from_template(template)
  end
end
