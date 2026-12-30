defmodule KhenesWeb.ClingsLive do
  @moduledoc """
  Who clings to someone, and whom they cling to. You can cling to anyone here
  without opening their page first.
  """

  use KhenesWeb, :live_view

  alias Khenes.{Accounts, Profiles, Social}

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    owner = Accounts.get_user!(id)
    scope = socket.assigns.current_scope

    if connected?(socket),
      do: Phoenix.PubSub.subscribe(Khenes.PubSub, "user:#{owner.id}:stats")

    {:ok,
     socket
     |> assign(owner: owner, profile: Profiles.get_or_create!(owner), user: scope && scope.user)
     |> assign_counts()}
  end

  defp assign_counts(%{assigns: %{owner: owner}} = socket) do
    assign(socket,
      clinger_count: Social.clinger_count(owner.id),
      cling_count: Social.cling_count(owner.id)
    )
  end

  @impl true
  def handle_params(_params, _url, socket) do
    %{owner: owner, user: user, live_action: kind, profile: profile} = socket.assigns

    people =
      if kind == :clingers, do: Social.list_clingers(owner.id), else: Social.list_clings(owner.id)

    title =
      if kind == :clingers,
        do: "Who clings to #{profile.display_name}",
        else: "Whom #{profile.display_name} clings to"

    {:noreply,
     assign(socket,
       page_title: title,
       people: people,
       clung: Social.clinging_set(user && user.id, Enum.map(people, & &1.id))
     )}
  end

  @impl true
  def handle_event("cling", _params, %{assigns: %{user: nil}} = socket),
    do: {:noreply, push_navigate(socket, to: ~p"/users/log-in")}

  def handle_event("cling", %{"id" => id}, %{assigns: %{user: user}} = socket) do
    change =
      if Social.toggle_cling(user.id, id), do: &MapSet.put(&1, id), else: &MapSet.delete(&1, id)

    {:noreply, socket |> update(:clung, change) |> assign_counts()}
  end

  # The people stay put while someone is reading; only the numbers follow.
  @impl true
  def handle_info({:stats_updated, _user_id}, socket), do: {:noreply, assign_counts(socket)}

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <div class="mx-auto max-w-2xl">
        <.link
          navigate={~p"/profile/#{@owner.id}"}
          class="flex items-center gap-3 w-fit group"
        >
          <.avatar
            avatar_url={@profile.avatar_url}
            display_name={@profile.display_name}
            size="size-12"
          />
          <h1 class="title group-hover:text-red">{@profile.display_name}</h1>
        </.link>

        <nav class="tabs mt-6" aria-label="Clingers and clings">
          <.link
            patch={~p"/profile/#{@owner.id}/clingers"}
            class="tab"
            aria-current={@live_action == :clingers && "page"}
          >
            {@clinger_count} {plural(@clinger_count, "Clinger")}
          </.link>
          <.link
            patch={~p"/profile/#{@owner.id}/clings"}
            class="tab"
            aria-current={@live_action == :clings && "page"}
          >
            {@cling_count} {plural(@cling_count, "Cling")}
          </.link>
        </nav>

        <div :if={@people != []} class="[&>*]:border-b [&>*]:border-rule">
          <.person_row
            :for={person <- @people}
            id={"person-#{person.id}"}
            user={person}
            clinging?={person.id in @clung}
            you?={@user != nil and @user.id == person.id}
          />
        </div>

        <p :if={@people == []} id="nobody" class="py-12 text-ink-2">
          {nobody(@live_action, @user && @user.id == @owner.id, @profile.display_name)}
        </p>
      </div>
    </Layouts.app>
    """
  end

  defp nobody(:clingers, true, _name),
    do: "Nobody clings to you yet. Go live or post something, and share it with people you know."

  defp nobody(:clingers, _, name), do: "Nobody clings to #{name} yet."
  defp nobody(:clings, true, _name), do: "You don't cling to anyone yet."
  defp nobody(:clings, _, name), do: "#{name} doesn't cling to anyone yet."
end
