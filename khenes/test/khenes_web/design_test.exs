defmodule KhenesWeb.DesignTest do
  @moduledoc """
  The design rules as a gate: flat surfaces, one red that can be read, no
  decoration that was ruled out, motion only from one file and never for show,
  fonts served by us, and a theme that defines every token twice.
  """
  use KhenesWeb.ConnCase, async: true

  import Khenes.AccountsFixtures

  @sources Path.wildcard("lib/khenes_web/**/*.{ex,heex}") ++ ["assets/css/app.css"]
  @scripts Path.wildcard("assets/js/**/*.{js,mjs}") -- ["assets/js/hls.js"]

  # class names and CSS that the design forbids
  @banned ~r/bg-gradient|linear-gradient|radial-gradient|backdrop-blur|backdrop-filter|blur-|shadow-|box-shadow|drop-shadow|border-l-|border-left|animate-|animation|@keyframes|rounded-3xl|base-content|base-100|base-200|base-300/

  test "no source file reintroduces banned decoration or daisyUI tokens" do
    offenders =
      for path <- @sources,
          {line, number} <- path |> File.read!() |> String.split("\n") |> Enum.with_index(1),
          String.trim(line) not in ["", "*/"],
          not (line =~ "No gradients"),
          # A page fades in over the last one. That is the whole of it.
          not (line =~ ~r/^::view-transition-.*animation-duration: 1\d\dms/),
          not (line =~ ~s(phx-debounce="blur")),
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

  test "only motion.mjs moves anything, briefly, once, and not for people who asked for less" do
    for path <- @scripts, path != "assets/js/ui/motion.mjs" do
      refute File.read!(path) =~ ~r/\.animate\(|@keyframes|style\.animation/, path
    end

    motion = File.read!("assets/js/ui/motion.mjs")
    refute motion =~ ~r/iterations|Infinity/
    assert motion =~ "prefers-reduced-motion"

    lasting =
      ~r/duration(?::| =) (\d+)|}, (\d+)\)/
      |> Regex.scan(motion, capture: :all_but_first)
      |> Enum.map(&(&1 |> List.last() |> String.to_integer()))
      |> Enum.sort(:desc)

    # A heart rising in a room, then everything else.
    assert [1200 | rest] = lasting
    assert rest != [] and Enum.all?(rest, &(&1 <= 250))
  end

  test "light and dark themes define the same tokens" do
    assert tokens("khenes-light") |> Map.keys() == tokens("khenes") |> Map.keys()
  end

  test "text can be read on everything it is put on, in both themes" do
    for theme <- ["khenes-light", "khenes"] do
      token = tokens(theme)

      for {text, surfaces} <- [
            {"ink", ~w(paper surface sunken red-wash)},
            {"ink-2", ~w(paper surface sunken red-wash)},
            {"ink-3", ~w(paper surface)},
            {"red", ~w(paper surface)},
            {"ok", ~w(paper surface)},
            {"on-red", ~w(red red-hover)}
          ],
          surface <- surfaces do
        contrast = contrast(token[text], token[surface])
        assert contrast >= 4.5, "#{text} on #{surface}, #{theme}: #{Float.round(contrast, 2)}"
      end
    end
  end

  defp tokens(theme) do
    css = File.read!("assets/css/app.css")
    [_, block] = Regex.run(~r/#{Regex.escape(~s([data-theme="#{theme}"]))} \{(.*?)\n\}/s, css)

    ~r/--([a-z0-9-]+): (.+);/
    |> Regex.scan(block, capture: :all_but_first)
    |> Map.new(&List.to_tuple/1)
  end

  # WCAG 2: 4.5 to 1 is the least for small text.
  defp contrast(a, b) do
    [dark, light] = Enum.sort([luminance(a), luminance(b)])
    (light + 0.05) / (dark + 0.05)
  end

  defp luminance("#" <> hex) do
    [r, g, b] =
      for <<channel::binary-size(2) <- hex>> do
        value = String.to_integer(channel, 16) / 255
        if value <= 0.04045, do: value / 12.92, else: ((value + 0.055) / 1.055) ** 2.4
      end

    0.2126 * r + 0.7152 * g + 0.0722 * b
  end
end
