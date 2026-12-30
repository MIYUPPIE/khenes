defmodule KhenesWeb.ClingsLive do
  @moduledoc """
  The Clingers (followers) / Clings (following) list for a profile — two
  tabs over the same follow graph `Khenes.Social` already exposes via the
  profile hub's stat pills. Each row carries its own Cling/Clinging
  button so a visitor can follow someone straight from the list without
  first opening their profile.
  """

  use KhenesWeb, :live_view

  alias Khenes.{Accounts, Profiles, Social}

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    owner = Accounts.get_user!(id)
    profile = Profiles.get_or_create!(owner)

    {:ok,
     socket
     |> assign(:owner, owner)
     |> assign(:profile, profile)
     |> assign(:clinger_count, Social.clinger_count(owner.id))
     |> assign(:cling_count, Social.cling_count(owner.id))}
  end

  @impl true
  def handle_params(_params, _url, socket) do
    kind = if socket.assigns.live_action == :clingers, do: :clingers, else: :clings
    {:noreply, socket |> assign(:kind, kind) |> assign_people()}
  end

  defp assign_people(socket) do
    owner_id = socket.assigns.owner.id
    viewer = current_viewer(socket)

    people =
      case socket.assigns.kind do
        :clingers -> Social.list_clingers(owner_id)
        :clings -> Social.list_clings(owner_id)
      end

    clinging_set = Social.clinging_set(viewer && viewer.id, Enum.map(people, & &1.id))

    socket
    |> assign(:people, people)
    |> assign(:clinging_set, clinging_set)
  end

  @impl true
  def handle_event("cling", %{"user_id" => user_id}, socket) do
    case current_viewer(socket) do
      nil ->
        {:noreply, push_navigate(socket, to: ~p"/users/log-in")}

      viewer ->
        {:ok, _} = Social.cling(viewer.id, user_id)

        {:noreply,
         socket
         |> update(:clinging_set, &MapSet.put(&1, user_id))
         |> maybe_bump_clinger_count(user_id, +1)}
    end
  end

  def handle_event("uncling", %{"user_id" => user_id}, socket) do
    case current_viewer(socket) do
      nil ->
        {:noreply, push_navigate(socket, to: ~p"/users/log-in")}

      viewer ->
        :ok = Social.uncling(viewer.id, user_id)

        {:noreply,
         socket
         |> update(:clinging_set, &MapSet.delete(&1, user_id))
         |> maybe_bump_clinger_count(user_id, -1)}
    end
  end

  defp maybe_bump_clinger_count(socket, user_id, delta) do
    if user_id == socket.assigns.owner.id do
      update(socket, :clinger_count, &(&1 + delta))
    else
      socket
    end
  end

  defp current_viewer(socket),
    do: socket.assigns.current_scope && socket.assigns.current_scope.user

  defp viewer(assigns), do: assigns.current_scope && assigns.current_scope.user

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} active={:profile}>
      <div class="mx-auto max-w-2xl">
        <.link
          navigate={~p"/profile/#{@owner.id}"}
          class="link inline-flex items-center gap-1.5 text-sm pb-4"
        >
          <.icon name="hero-arrow-left" /> Profile
        </.link>
        <.page_header title={@profile.display_name} subtitle="Clingers and Clings" />

        <div class="tabs">
          <.link
            patch={~p"/profile/#{@owner.id}/clingers"}
            class="tab"
            aria-current={@kind == :clingers && "page"}
          >
            {@clinger_count} Clingers
          </.link>
          <.link
            patch={~p"/profile/#{@owner.id}/clings"}
            class="tab"
            aria-current={@kind == :clings && "page"}
          >
            {@cling_count} Clings
          </.link>
        </div>

        <div :if={@people != []} class="[&>*]:border-b [&>*]:border-rule">
          <div :for={person <- @people} class="row">
            <.link navigate={~p"/profile/#{person.id}"} class="flex items-center gap-3 flex-1 min-w-0">
              <.avatar
                avatar_url={person.profile.avatar_url}
                display_name={person.profile.display_name}
                size="size-11"
              />
              <span class="min-w-0">
                <span class="row-title block truncate">{person.profile.display_name}</span>
                <span :if={person.profile.tagline not in [nil, ""]} class="meta block truncate">
                  {person.profile.tagline}
                </span>
              </span>
            </.link>

            <div :if={!viewer(assigns) || viewer(assigns).id != person.id} class="shrink-0">
              <button
                :if={!MapSet.member?(@clinging_set, person.id)}
                phx-click="cling"
                phx-value-user_id={person.id}
                class="btn btn-primary btn-sm"
              >
                Cling
              </button>
              <button
                :if={MapSet.member?(@clinging_set, person.id)}
                phx-click="uncling"
                phx-value-user_id={person.id}
                class="btn btn-sm"
              >
                Clinging
              </button>
            </div>
          </div>
        </div>

        <p :if={@people == []} class="meta py-10 border-b border-rule">
          {if @kind == :clingers, do: "No Clingers yet.", else: "Not clinging to anyone yet."}
        </p>
      </div>
    </Layouts.app>
    """
  end
end
