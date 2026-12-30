defmodule KhenesWeb.DesignTest do
  @moduledoc """
  The design rules as a gate: flat surfaces, one red, no decoration that was
  ruled out, fonts served by us, and a theme that defines every token twice.
  """
  use KhenesWeb.ConnCase, async: true

  import Khenes.AccountsFixtures

  @sources Path.wildcard("lib/khenes_web/**/*.{ex,heex}") ++ ["assets/css/app.css"]

  # class names and CSS that the design forbids
  @banned ~r/bg-gradient|linear-gradient|radial-gradient|backdrop-blur|backdrop-filter|blur-|shadow-|box-shadow|drop-shadow|border-l-|border-left|animate-|animation|@keyframes|rounded-3xl|base-content|base-100|base-200|base-300/

  test "no source file reintroduces banned decoration or daisyUI tokens" do
    offenders =
      for path <- @sources,
          {line, number} <- path |> File.read!() |> String.split("\n") |> Enum.with_index(1),
          String.trim(line) not in ["", "*/"],
          not (line =~ "No gradients"),
          line =~ @banned,
          do: "#{path}:#{number}: #{String.trim(line)}"

    assert offenders == []
  end

  test "pages carry no em dashes and load nothing from third parties", %{conn: conn} do
    user = user_fixture()

    pages =
      for path <- ~w(/ /feed /gatherings /users/log-in /users/register) do
        {path, conn |> get(path) |> html_response(200)}
      end ++
        for path <-
              ~w(/feed /notifications /gatherings/new /users/settings /profile/#{user.id}) do
          {path, conn |> log_in_user(user) |> get(path) |> html_response(200)}
        end

    for {path, html} <- pages do
      body = Regex.replace(~r/<script.*?<\/script>|<!--.*?-->/s, html, "")
      refute body =~ "—", "em dash on #{path}"
      refute html =~ ~r/(href|src)="https?:\/\/fonts\./, "third-party font on #{path}"
    end
  end

  test "text that keeps its line breaks starts where its element starts", %{conn: conn} do
    {:ok, post} = Khenes.Posts.create_tiding(user_fixture().id, %{"body" => "First line"})

    for path <- [~p"/feed", ~p"/posts/#{post.id}"] do
      html = conn |> get(path) |> html_response(200)
      assert html =~ ~r/whitespace-pre-line[^>]*>First line/, "stray blank line on #{path}"
    end
  end

  test "light and dark themes define the same tokens" do
    css = File.read!("assets/css/app.css")

    tokens = fn selector ->
      [_, block] = Regex.run(~r/#{Regex.escape(selector)} \{(.*?)\n\}/s, css)
      ~r/(--[a-z0-9-]+):/ |> Regex.scan(block) |> Enum.map(&List.last/1) |> Enum.sort()
    end

    assert tokens.(~s([data-theme="khenes-light"])) == tokens.(~s([data-theme="khenes"]))
  end
end
