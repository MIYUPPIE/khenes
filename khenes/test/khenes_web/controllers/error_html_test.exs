defmodule KhenesWeb.ErrorHTMLTest do
  use KhenesWeb.ConnCase, async: true

  # Bring render_to_string/4 for testing custom views
  import Phoenix.Template, only: [render_to_string: 4]

  test "404 and 500 are branded pages with a way home" do
    for {status, heading} <- [{"404", "Page not found"}, {"500", "Something went wrong"}] do
      html = render_to_string(KhenesWeb.ErrorHTML, status, "html", [])

      assert html =~ heading
      assert html =~ "Back to Khenes"
      assert html =~ "/assets/css/app.css"
      refute html =~ "—"
    end
  end

  test "other statuses render as plain text" do
    assert render_to_string(KhenesWeb.ErrorHTML, "403", "html", []) == "Forbidden"
  end
end
