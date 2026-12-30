defmodule KhenesWeb.ProfileLive do
  @moduledoc """
  Someone's page: who they are, whether they are live, and everything they have
  posted. On your own you can also change how you look and post something.
  """

  use KhenesWeb, :live_view

  alias Khenes.{Accounts, Gatherings, Posts, Profiles, Social}
  alias Khenes.Posts.{ImageProcessor, Storage}
  alias KhenesWeb.{ComingUp, OnAir}
  alias KhenesWeb.PostLive.{Composer, List}

  @kinds %{"recordings" => :audio, "photos" => :image_set, "tidings" => :tiding}

  @impl true
  def mount(%{"id" => id} = params, _session, socket) do
    owner = Accounts.get_user!(id)
    profile = Profiles.get_or_create!(owner)
    scope = socket.assigns.current_scope
    user = scope && scope.user
    mine? = user != nil and user.id == owner.id

    if connected?(socket),
      do: Phoenix.PubSub.subscribe(Khenes.PubSub, "user:#{owner.id}:stats")

    {:ok,
     socket
     |> assign(
       page_title: profile.display_name,
       page_description: profile.tagline || "#{profile.display_name} on Khenes",
       page_image: profile.avatar_url,
       owner: owner,
       profile: profile,
       user: user,
       mine?: mine?,
       show: params["show"],
       composing: mine? && Composer.reopen(socket),
       profile_form: to_form(Profiles.change_profile(profile))
     )
     |> assign_stats()
     # First in line: the two below keep these messages to themselves.
     |> attach_hook(:numbers, :handle_info, &numbers/2)
     |> ComingUp.follow({:host, owner.id}, viewer: user, limit: 5)
     |> OnAir.follow()
     |> List.start({:people, [owner.id]},
       viewer: user,
       topic: owner.id,
       kind: @kinds[params["show"]]
     )
     |> allow_picture(:avatar, 10_000_000)
     |> allow_picture(:cover, 15_000_000)}
  end

  defp allow_picture(socket, name, most) do
    allow_upload(socket, name,
      accept: ~w(.jpg .jpeg .png .webp),
      max_entries: 1,
      max_file_size: most,
      auto_upload: true,
      progress: &store_picture/3
    )
  end

  defp assign_stats(%{assigns: %{owner: owner, user: user}} = socket) do
    assign(socket,
      clinger_count: Social.clinger_count(owner.id),
      cling_count: Social.cling_count(owner.id),
      post_count: Posts.count_for_user(owner.id),
      gathering_count: Gatherings.count_for_user(owner.id),
      clinging?: user != nil and Social.clinging?(user.id, owner.id)
    )
  end

  @impl true
  def handle_params(params, _url, socket) do
    show = params["show"]

    if show == socket.assigns.show,
      do: {:noreply, socket},
      else: {:noreply, socket |> assign(:show, show) |> List.restart(%{kind: @kinds[show]})}
  end

  # ── Events ────────────────────────────────────────────────────────────

  @impl true
  def handle_event("cling", _params, %{assigns: %{user: nil}} = socket),
    do: {:noreply, push_navigate(socket, to: ~p"/users/log-in")}

  def handle_event("cling", _params, %{assigns: %{user: user, owner: owner}} = socket) do
    Social.toggle_cling(user.id, owner.id)
    {:noreply, assign_stats(socket)}
  end

  def handle_event(
        "validate_profile",
        %{"profile" => params},
        %{assigns: %{mine?: true}} = socket
      ) do
    form =
      socket.assigns.profile
      |> Profiles.change_profile(written(params))
      |> to_form(action: :validate)

    {:noreply, assign(socket, :profile_form, form)}
  end

  def handle_event("save_profile", %{"profile" => params}, %{assigns: %{mine?: true}} = socket) do
    case Profiles.update_profile(socket.assigns.profile, written(params)) do
      {:ok, profile} ->
        {:noreply,
         socket
         |> put_profile(profile)
         |> assign(:profile_form, to_form(Profiles.change_profile(profile)))
         |> push_event("dialog", %{id: "edit-profile", open: false})}

      {:error, changeset} ->
        {:noreply, assign(socket, :profile_form, to_form(changeset))}
    end
  end

  # Choosing a picture starts its upload; store_picture/3 takes it from there.
  def handle_event("choose_picture", _params, socket), do: {:noreply, socket}

  # The new name or picture, everywhere this page shows it: the header and the box
  # to write in know their owner as the one who is logged in, and so do the posts.
  defp put_profile(%{assigns: %{current_scope: scope, user: user}} = socket, profile) do
    user = %{user | profile: profile}

    socket
    |> assign(
      profile: profile,
      page_title: profile.display_name,
      user: user,
      current_scope: %{scope | user: user}
    )
    |> List.restart()
  end

  # What the form asks for. A browser can send anything, such as the address of a
  # picture that was never uploaded, or another owner.
  defp written(params), do: Map.take(params, ~w(display_name tagline bio))

  defp store_picture(name, %{done?: true} = entry, %{assigns: %{mine?: true}} = socket) do
    stored =
      consume_uploaded_entry(socket, entry, fn %{path: path} ->
        with {:ok, processed, _size} <- ImageProcessor.process(path),
             key = "profiles/#{name}s/#{Ecto.UUID.generate()}.jpg",
             {:ok, url} <- Storage.put(processed, key, "image/jpeg") do
          File.rm(processed)
          {:ok, url}
        else
          _ -> {:ok, nil}
        end
      end)

    with url when url != nil <- stored,
         {:ok, profile} <-
           Profiles.update_profile(socket.assigns.profile, %{"#{name}_url" => url}) do
      {:noreply, put_profile(socket, profile)}
    else
      _ -> {:noreply, put_flash(socket, :error, "That isn't a picture we can use. Try another.")}
    end
  end

  defp store_picture(_name, _entry, socket), do: {:noreply, socket}

  defp numbers({news, _id}, %{assigns: %{owner: owner}} = socket)
       when news in [:new_post, :post_deleted],
       do: {:cont, assign(socket, :post_count, Posts.count_for_user(owner.id))}

  defp numbers(_message, socket), do: {:cont, socket}

  @impl true
  def handle_info({:stats_updated, _user_id}, socket), do: {:noreply, assign_stats(socket)}
  def handle_info(_message, socket), do: {:noreply, socket}

  # ── Render ────────────────────────────────────────────────────────────

  @impl true
  def render(assigns) do
    assigns =
      assign(assigns,
        room: Enum.find(assigns.on_air, &(&1.gathering.user_id == assigns.owner.id)),
        name: assigns.profile.display_name
      )

    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} active={@mine? && :profile}>
      <div class="mx-auto max-w-2xl">
        {cover(assigns)}

        <header class="relative">
          <div class="flex items-end justify-between gap-4">
            <div class={["relative shrink-0", (@profile.cover_url || @mine?) && "-mt-12 ml-3"]}>
              <div class="rounded-full border-4 border-paper bg-paper">
                <.avatar
                  avatar_url={@profile.avatar_url}
                  display_name={@name}
                  size="size-24 sm:size-28"
                />
              </div>
              <form :if={@mine?} id="avatar-form" phx-change="choose_picture">
                <label
                  class="btn btn-icon btn-round absolute right-0 bottom-0 bg-surface! has-focus-visible:outline-2 has-focus-visible:outline-red"
                  title="Change your photo"
                >
                  <.icon name="hero-camera" />
                  <span class="sr-only">Change your photo</span>
                  <.live_file_input upload={@uploads.avatar} class="sr-only" />
                </label>
              </form>
            </div>

            <div class="flex gap-2 pb-1">
              <.share_button path={~p"/profile/#{@owner.id}"} title={"#{@name} on Khenes"} />
              <.cling_button
                :if={!@mine?}
                id="cling"
                user_id={@owner.id}
                clinging?={@clinging?}
              />
              <button
                :if={@mine?}
                type="button"
                id="edit"
                data-dialog-open="edit-profile"
                class="btn btn-sm"
              >
                Edit profile
              </button>
            </div>
          </div>

          <h1 class="title mt-4">{@name}</h1>
          <p :if={@profile.tagline not in [nil, ""]} class="mt-1.5 text-lg text-ink-2">
            {@profile.tagline}
          </p>
          <.words
            :if={@profile.bio not in [nil, ""]}
            text={@profile.bio}
            class="mt-4 leading-relaxed max-w-xl"
          />
          <button
            :if={@mine? && @profile.tagline in [nil, ""]}
            type="button"
            data-dialog-open="edit-profile"
            class="link mt-1.5 text-sm"
          >
            Say in one line who you are
          </button>
        </header>

        <.link
          :if={@room}
          id="live-banner"
          navigate={~p"/gatherings/#{@room.gathering.id}"}
          class="note note-alert mt-6 flex items-center gap-4"
        >
          <span class="flex-1 min-w-0">
            <span class="live">Live now</span>
            <span class="block text-base font-semibold truncate">{@room.gathering.title}</span>
          </span>
          <span class="btn btn-primary btn-sm shrink-0">{if @mine?, do: "Open", else: "Join"}</span>
        </.link>

        <section
          :if={@coming_up != []}
          id="coming-up"
          class="mt-6"
          aria-labelledby="coming-up-title"
        >
          <h2 id="coming-up-title" class="heading pb-3">Coming up</h2>
          <div class="rows">
            <.plan_row :for={plan <- @coming_up} plan={plan} viewer={@user} by?={false} />
          </div>
        </section>

        <div id="stats" class="mt-6 grid grid-cols-4 gap-3 border-y border-rule">
          <.stat count={@post_count} label={plural(@post_count, "Post")} />
          <.stat count={@gathering_count} label={plural(@gathering_count, "Gathering")} />
          <.stat
            count={@clinger_count}
            label={plural(@clinger_count, "Clinger")}
            navigate={~p"/profile/#{@owner.id}/clingers"}
          />
          <.stat
            count={@cling_count}
            label={plural(@cling_count, "Cling")}
            navigate={~p"/profile/#{@owner.id}/clings"}
          />
        </div>

        <div :if={@mine?} class="mt-6">
          <.live_component module={Composer} id="composer-live" viewer={@user} open={@composing} />
        </div>

        <nav class="tabs mt-6" aria-label="What to show">
          <.link
            :for={
              {show, name} <- [
                {nil, "All"},
                {"recordings", "Recordings"},
                {"photos", "Photos"},
                {"tidings", "Tidings"}
              ]
            }
            patch={
              if show, do: ~p"/profile/#{@owner.id}?show=#{show}", else: ~p"/profile/#{@owner.id}"
            }
            class="tab"
            aria-current={@show == show && "page"}
          >
            {name}
          </.link>
        </nav>

        <List.posts list={@list} posts={@streams.posts} label={"Posts by #{@name}"}>
          <:empty>
            <p id="nothing" class="py-12 text-ink-2">
              {nothing(@show, @mine?, @name)}
            </p>
          </:empty>
        </List.posts>
      </div>

      <.dialog :if={@mine?} id="edit-profile" title="Edit profile">
        <.form
          for={@profile_form}
          id="edit-profile-form"
          phx-change="validate_profile"
          phx-submit="save_profile"
          class="space-y-4"
        >
          <.input
            field={@profile_form[:display_name]}
            type="text"
            label="Name"
            maxlength="80"
            required
          />
          <.input
            field={@profile_form[:tagline]}
            type="text"
            label="Tagline"
            maxlength="160"
            placeholder="One line about you, under your name"
          />
          <.input
            field={@profile_form[:bio]}
            type="textarea"
            label="Bio"
            maxlength="2000"
            placeholder="Who you are and what you talk about"
            rows="4"
          />
          <div class="flex justify-end gap-2 pt-2">
            <button type="button" data-dialog-close class="btn btn-quiet">Cancel</button>
            <button type="submit" phx-disable-with="Saving…" class="btn btn-primary">Save</button>
          </div>
        </.form>
      </.dialog>
    </Layouts.app>
    """
  end

  defp cover(assigns) do
    ~H"""
    <div
      :if={@profile.cover_url || @mine?}
      class="relative h-36 sm:h-52 rounded-lg overflow-hidden bg-sunken"
    >
      <div
        :if={@profile.cover_url}
        id="cover"
        class="absolute inset-0 bg-cover bg-center"
        style={picture_style(@profile.cover_url)}
      >
      </div>
      <form :if={@mine?} id="cover-form" phx-change="choose_picture">
        <label class="btn btn-sm absolute right-3 bottom-3 bg-surface! has-focus-visible:outline-2 has-focus-visible:outline-red">
          <.icon name="hero-camera" />
          {if @profile.cover_url, do: "Change cover", else: "Add a cover"}
          <.live_file_input upload={@uploads.cover} class="sr-only" />
        </label>
      </form>
    </div>
    """
  end

  defp nothing(nil, true, _name), do: "Nothing here yet. Your first tiding goes right above."
  defp nothing(nil, false, name), do: "#{name} hasn't posted anything yet."
  defp nothing(show, true, _name) when is_map_key(@kinds, show), do: "You have no #{show} yet."
  defp nothing(show, false, _name) when is_map_key(@kinds, show), do: "No #{show} yet."
  defp nothing(_other, mine?, name), do: nothing(nil, mine?, name)
end
