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

  test "an avatar keeps the initial under the picture, for when the file is missing" do
    with_picture = %{display_name: "Ada Obi", avatar_url: "/uploads/ada.jpg"}
    html = render_component(&KhenesComponents.avatar/1, with_picture)
    assert html =~ ~r/avatar-initial[^>]*>\s*A\s*</
    assert html =~ ~s|background-image: url(&quot;/uploads/ada.jpg&quot;)|
    assert html =~ ~s(aria-label="Ada Obi")
    # An <img> without its file is a broken-image mark over the letter.
    refute html =~ "<img"

    refute render_component(&KhenesComponents.avatar/1, %{display_name: "Ada Obi"}) =~ "url("
  end

  test "an address cannot get out of the style it is put in" do
    assert KhenesComponents.picture_style(~S|/a.jpg"); position: fixed; x: url("|) ==
             ~S|background-image: url("/a.jpg%22);%20position:%20fixed;%20x:%20url(%22")|

    assert KhenesComponents.picture_style("/a\\\n.jpg") ==
             ~S|background-image: url("/a%5C%0A.jpg")|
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
