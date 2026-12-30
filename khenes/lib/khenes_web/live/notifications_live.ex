defmodule KhenesWeb.NotificationsLive do
  @moduledoc """
  The notification inbox — clings, comments, reactions, and
  gathering-live events addressed to the current user, newest first.
  Opening the page marks everything read, the same moment the nav
  bell's badge would clear, matching how most social apps treat an
  inbox: unread until seen, not until dismissed one by one.
  """

  use KhenesWeb, :live_view

  on_mount {KhenesWeb.UserAuth, :require_authenticated}

  alias Khenes.Notifications

  @impl true
  def mount(_params, _session, socket) do
    user = socket.assigns.current_scope.user

    if connected?(socket) do
      Phoenix.PubSub.subscribe(Khenes.PubSub, "user:#{user.id}:notifications")
    end

    Notifications.mark_all_read(user.id)

    {:ok, assign(socket, :notifications, Notifications.list_for_user(user.id))}
  end

  @impl true
  def handle_info({:notification_created, _notification}, socket) do
    user_id = socket.assigns.current_scope.user.id
    Notifications.mark_all_read(user_id)
    {:noreply, assign(socket, :notifications, Notifications.list_for_user(user_id))}
  end

  def handle_info(_msg, socket), do: {:noreply, socket}

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} active={:alerts}>
      <div class="mx-auto max-w-2xl">
        <.page_header title="Notifications" subtitle="Clings, comments, reactions and live rooms." />

        <div :if={@notifications != []} class="rows">
          <.link :for={n <- @notifications} navigate={notification_target(n)} class="row">
            <.avatar
              :if={n.actor}
              avatar_url={n.actor.profile.avatar_url}
              display_name={n.actor.profile.display_name}
              size="size-10"
            />
            <span
              :if={!n.actor}
              class="flex items-center justify-center size-10 rounded-full bg-sunken shrink-0"
            >
              <.icon name={notification_icon(n)} class="size-5" />
            </span>
            <span class="flex-1 min-w-0">
              <span class="block text-sm leading-snug">
                <span :if={n.actor} class="row-title">{n.actor.profile.display_name}</span>
                {notification_message(n)}
              </span>
              <span class="meta">{time_ago(n.inserted_at)}</span>
            </span>
            <.icon name={notification_icon(n)} class="size-4 shrink-0 text-ink-3" />
          </.link>
        </div>

        <.empty_state :if={@notifications == []} title="No notifications yet.">
          Clings, comments, reactions and live Gatherings from people you follow will show up here.
        </.empty_state>
      </div>
    </Layouts.app>
    """
  end

  defp notification_target(%{type: :cling, actor_id: actor_id}), do: ~p"/profile/#{actor_id}"
  defp notification_target(%{type: :comment, post_id: post_id}), do: ~p"/posts/#{post_id}"
  defp notification_target(%{type: :reaction, post_id: post_id}), do: ~p"/posts/#{post_id}"

  defp notification_target(%{type: :gathering_live, gathering_id: gathering_id}),
    do: ~p"/gatherings/#{gathering_id}"

  defp notification_target(%{type: :transcript_ready, gathering_id: gathering_id}),
    do: ~p"/gatherings/#{gathering_id}"

  defp notification_icon(%{type: :cling}), do: "hero-user-plus"
  defp notification_icon(%{type: :comment}), do: "hero-chat-bubble-left"
  defp notification_icon(%{type: :reaction, reaction_kind: :torch}), do: "hero-fire"
  defp notification_icon(%{type: :reaction}), do: "hero-heart"
  defp notification_icon(%{type: :gathering_live}), do: "hero-signal"
  defp notification_icon(%{type: :transcript_ready}), do: "hero-document-text"

  defp notification_message(%{type: :cling}), do: "started clinging to you"
  defp notification_message(%{type: :comment}), do: "commented on your post"
  defp notification_message(%{type: :reaction, reaction_kind: :torch}), do: "torched your post"
  defp notification_message(%{type: :reaction}), do: "hearted your post"
  defp notification_message(%{type: :gathering_live}), do: "is live now"

  defp notification_message(%{type: :transcript_ready}),
    do: "Your Gathering's transcript is ready"
end
