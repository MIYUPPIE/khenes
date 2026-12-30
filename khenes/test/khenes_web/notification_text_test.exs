defmodule KhenesWeb.NotificationTextTest do
  use ExUnit.Case, async: true

  alias Khenes.Notifications.Notification
  alias KhenesWeb.NotificationText

  @about %{actor_id: "a", post_id: "p", gathering_id: "g", reaction_kind: nil}

  test "every type there is has words, an icon and a place to go" do
    for type <- Ecto.Enum.values(Notification, :type) do
      notification = Map.put(@about, :type, type)
      assert NotificationText.message(notification) != ""
      assert "hero-" <> _ = NotificationText.icon(notification)
      assert "/" <> _ = NotificationText.path(notification)
    end
  end

  test "leads to what it is about" do
    assert NotificationText.path(Map.put(@about, :type, :cling)) == "/profile/a"
    assert NotificationText.path(Map.put(@about, :type, :comment)) == "/posts/p"
    assert NotificationText.path(Map.put(@about, :type, :gathering_live)) == "/gatherings/g"
  end

  test "a room that is over is not said to be live" do
    live = Map.put(@about, :type, :gathering_live)
    assert NotificationText.message(Map.put(live, :gathering, %{status: :live})) == "is live"
    assert NotificationText.message(Map.put(live, :gathering, %{status: :ended})) == "was live"
  end

  test "every icon is one the stylesheet has" do
    css = File.read!("lib/khenes_web/notification_text.ex")

    for type <- Ecto.Enum.values(Notification, :type) do
      # Tailwind only makes the ones it finds written out in full.
      assert css =~ ~s("#{NotificationText.icon(Map.put(@about, :type, type))}")
    end
  end

  test "a torch is not a heart" do
    torch = %{@about | reaction_kind: :torch} |> Map.put(:type, :reaction)
    heart = %{@about | reaction_kind: :heart} |> Map.put(:type, :reaction)
    assert NotificationText.message(torch) =~ "torch"
    assert NotificationText.message(heart) =~ "hearted"
    refute NotificationText.icon(torch) == NotificationText.icon(heart)
  end
end
