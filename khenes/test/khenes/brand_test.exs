defmodule Khenes.BrandTest do
  use ExUnit.Case, async: true

  # The only places allowed to mention the old name: they migrate away from it.
  @allowed [
    "priv/repo/migrations/20261230000000_rename_oban_workers.exs",
    "test/khenes/rename_oban_workers_test.exs",
    "test/khenes/brand_test.exs",
    "deploy/UPGRADING.md"
  ]

  test "no file or path still carries the old product name" do
    {out, 0} = System.cmd("git", ~w(ls-files -z --cached --others --exclude-standard))

    offenders =
      for path <- String.split(out, <<0>>, trim: true),
          path not in @allowed,
          File.regular?(path),
          path =~ ~r/agora/i or old_name_in?(path),
          do: path

    assert offenders == []
  end

  test "every brand asset the app links to exists" do
    for asset <-
          ~w(favicon.ico images/logo.svg fonts/inter-latin-wght-normal.woff2
             fonts/newsreader-latin-wght-normal.woff2 images/icons/icon-192.png
             images/icons/icon-512.png images/icons/icon-maskable-512.png
             images/icons/apple-touch-icon.png images/icons/tab.png) do
      assert File.regular?(Path.join("priv/static", asset)), asset
    end
  end

  test "the logo is one drawing in its own red, with the tagline apart from it" do
    svg = File.read!("priv/static/images/logo.svg")

    assert ["mark", "word", "tagline"] ==
             ~r/id="(\w+)"/ |> Regex.scan(svg) |> Enum.map(&Enum.at(&1, 1))

    assert svg =~ "#ed1f24"
    assert File.read!("assets/css/app.css") =~ "--brand: #ed1f24;"
  end

  # Binary files are skipped: compressed image bytes can spell anything.
  defp old_name_in?(path) do
    data = File.read!(path)
    String.valid?(data) and data =~ ~r/agora/i
  end
end
