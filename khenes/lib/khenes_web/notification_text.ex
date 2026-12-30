defmodule KhenesWeb.NotificationText do
  @moduledoc """
  What a notification says and where it leads, the same in the inbox and in the
  message that pops up when it arrives. Takes a notification or an entry from
  `Khenes.Notifications.group/1`.
  """

  use Phoenix.VerifiedRoutes,
    endpoint: KhenesWeb.Endpoint,
    router: KhenesWeb.Router,
    statics: KhenesWeb.static_paths()

  @doc "What happened, to follow someone's name."
  def message(%{type: :cling}), do: "clings to you now"
  def message(%{type: :comment}), do: "commented on your post"
  def message(%{type: :reaction, reaction_kind: :torch}), do: "gave your post a torch"
  def message(%{type: :reaction}), do: "hearted your post"
  def message(%{type: :gathering_live, gathering: %{status: :ended}}), do: "was live"
  def message(%{type: :gathering_live}), do: "is live"
  def message(%{type: :gathering_planned}), do: "is going live"

  def message(%{type: :gathering_soon, gathering: %{status: :scheduled}}),
    do: "is about to go live"

  def message(%{type: :gathering_soon}), do: "was about to go live"
  def message(%{type: :gathering_moved}), do: "goes live at another time"
  def message(%{type: :gathering_cancelled}), do: "called a Gathering off"
  def message(%{type: :transcript_ready}), do: "The transcript of your Gathering is ready"

  def icon(%{type: :cling}), do: "hero-user-plus-solid"
  def icon(%{type: :comment}), do: "hero-chat-bubble-left-solid"
  def icon(%{type: :reaction, reaction_kind: :torch}), do: "hero-fire-solid"
  def icon(%{type: :reaction}), do: "hero-heart-solid"
  def icon(%{type: :gathering_live}), do: "hero-signal-solid"
  def icon(%{type: :gathering_soon}), do: "hero-bell-solid"
  def icon(%{type: :gathering_cancelled}), do: "hero-calendar-solid"

  def icon(%{type: type}) when type in [:gathering_planned, :gathering_moved],
    do: "hero-calendar-solid"

  def icon(%{type: :transcript_ready}), do: "hero-document-text-solid"

  def path(%{type: :cling, actor_id: id}), do: ~p"/profile/#{id}"
  def path(%{type: type, post_id: id}) when type in [:comment, :reaction], do: ~p"/posts/#{id}"
  def path(%{gathering_id: id}), do: ~p"/gatherings/#{id}"
end
