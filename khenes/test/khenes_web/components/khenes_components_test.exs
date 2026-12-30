defmodule KhenesWeb.KhenesComponentsTest do
  use ExUnit.Case, async: true

  import Phoenix.LiveViewTest, only: [render_component: 2]

  alias KhenesWeb.{CoreComponents, KhenesComponents}

  describe "format_duration/1" do
    test "formats whole minutes" do
      assert KhenesComponents.format_duration(60_000) == "1:00"
    end

    test "pads seconds under 10" do
      assert KhenesComponents.format_duration(65_000) == "1:05"
    end

    test "handles durations under a minute" do
      assert KhenesComponents.format_duration(3_000) == "0:03"
    end

    test "handles multi-digit minutes" do
      assert KhenesComponents.format_duration(754_000) == "12:34"
    end

    test "counts hours from an hour up" do
      assert KhenesComponents.format_duration(3_599_999) == "59:59"
      assert KhenesComponents.format_duration(3_725_000) == "1:02:05"
    end

    test "says nothing yet when the length is unknown" do
      assert KhenesComponents.format_duration(nil) == "0:00"
    end
  end

  test "plural/3 agrees with its number" do
    assert KhenesComponents.plural(1, "listener") == "listener"
    assert KhenesComponents.plural(0, "listener") == "listeners"
    assert KhenesComponents.plural(1, "person", "people") == "person"
    assert KhenesComponents.plural(12, "person", "people") == "people"
  end

  test "a flash is shown as the row it is" do
    assert %Phoenix.LiveView.JS{ops: [["show", %{display: "flex"}]]} = CoreComponents.show("#a")
  end

  describe "logo/1" do
    test "is named, drawn in the brand red, and leaves the small print out" do
      html = render_component(&CoreComponents.logo/1, %{})
      assert html =~ ~s(aria-label="Khenes")
      assert html =~ "fill-brand"
      refute html =~ "fill-current"
    end

    test "carries the tagline where there is room to read it" do
      assert render_component(&CoreComponents.logo/1, %{tagline: true}) =~ "fill-current"
    end
  end
end
