defmodule KhenesWeb.ProfileLive do
  @moduledoc """
  The profile hub: cover, avatar, name, tagline, stats, the owner's actions
  and the post list.
  """

  use KhenesWeb, :live_view

  alias Khenes.{Accounts, Gatherings, Posts, Profiles, Social}
  alias Khenes.Posts.{ImageProcessor, Storage}

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    owner = Accounts.get_user!(id)
    profile = Profiles.get_or_create!(owner)
    viewer = socket.assigns.current_scope && socket.assigns.current_scope.user
    is_owner = !!(viewer && viewer.id == owner.id)

    if connected?(socket) do
      Phoenix.PubSub.subscribe(Khenes.PubSub, "user:#{owner.id}:stats")

      if is_owner do
        Phoenix.PubSub.subscribe(Khenes.PubSub, "user:#{owner.id}:notifications")
      end
    end

    {:ok,
     socket
     |> assign(:owner, owner)
     |> assign(:profile, profile)
     |> assign(:is_owner, is_owner)
     |> assign(:composer, nil)
     |> assign(:live_now, [])
     |> assign(:profile_form, to_form(Profiles.change_profile(profile)))
     |> assign_stats(owner.id, viewer)
     |> assign_posts()
     |> allow_upload(:images,
       accept: ~w(.jpg .jpeg .png),
       max_entries: 5,
       max_file_size: 25_000_000
     )
     |> allow_upload(:avatar,
       accept: ~w(.jpg .jpeg .png),
       max_entries: 1,
       max_file_size: 10_000_000,
       auto_upload: true,
       progress: &handle_progress/3
     )
     |> allow_upload(:cover,
       accept: ~w(.jpg .jpeg .png),
       max_entries: 1,
       max_file_size: 15_000_000,
       auto_upload: true,
       progress: &handle_progress/3
     )}
  end

  defp assign_stats(socket, owner_id, viewer) do
    socket
    |> assign(:clinger_count, Social.clinger_count(owner_id))
    |> assign(:cling_count, Social.cling_count(owner_id))
    |> assign(:post_count, Posts.count_for_user(owner_id))
    |> assign(:gathering_count, Gatherings.count_for_user(owner_id))
    |> assign(
      :clinging?,
      !!(viewer && viewer.id != owner_id && Social.clinging?(viewer.id, owner_id))
    )
  end

  defp assign_posts(socket) do
    assign(socket, :posts, Posts.list_for_user(socket.assigns.owner.id))
  end

  @impl true
  def handle_event("cling", _params, socket) do
    case current_viewer(socket) do
      nil ->
        {:noreply, push_navigate(socket, to: ~p"/users/log-in")}

      viewer ->
        {:ok, _} = Social.cling(viewer.id, socket.assigns.owner.id)
        {:noreply, assign_stats(socket, socket.assigns.owner.id, viewer)}
    end
  end

  def handle_event("uncling", _params, socket) do
    case current_viewer(socket) do
      nil ->
        {:noreply, push_navigate(socket, to: ~p"/users/log-in")}

      viewer ->
        :ok = Social.uncling(viewer.id, socket.assigns.owner.id)
        {:noreply, assign_stats(socket, socket.assigns.owner.id, viewer)}
    end
  end

  def handle_event("validate_profile", %{"profile" => params}, socket) do
    if socket.assigns.is_owner do
      form =
        socket.assigns.profile
        |> Profiles.change_profile(params)
        |> Map.put(:action, :validate)
        |> to_form()

      {:noreply, assign(socket, :profile_form, form)}
    else
      {:noreply, socket}
    end
  end

  def handle_event("save_profile", %{"profile" => params}, socket) do
    if socket.assigns.is_owner do
      case Profiles.update_profile(socket.assigns.profile, params) do
        {:ok, profile} ->
          {:noreply,
           socket
           |> assign(:profile, profile)
           |> assign(:profile_form, to_form(Profiles.change_profile(profile)))
           |> put_flash(:info, "Profile updated.")}

        {:error, changeset} ->
          {:noreply, assign(socket, :profile_form, to_form(changeset))}
      end
    else
      {:noreply, socket}
    end
  end

  def handle_event("open_composer", %{"kind" => kind}, socket) do
    {:noreply, assign(socket, :composer, String.to_existing_atom(kind))}
  end

  def handle_event("close_composer", _params, socket) do
    {:noreply, assign(socket, :composer, nil)}
  end

  def handle_event("validate_images", _params, socket), do: {:noreply, socket}
  def handle_event("validate_avatar", _params, socket), do: {:noreply, socket}
  def handle_event("validate_cover", _params, socket), do: {:noreply, socket}

  def handle_event("cancel_upload", %{"ref" => ref}, socket) do
    {:noreply, cancel_upload(socket, :images, ref)}
  end

  def handle_event("post_tiding", %{"tiding" => %{"body" => body}}, socket) do
    with true <- socket.assigns.is_owner,
         {:ok, _post} <- Posts.create_tiding(socket.assigns.owner.id, %{"body" => body}) do
      {:noreply,
       socket
       |> assign(:composer, nil)
       |> assign_posts()
       |> assign(:post_count, Posts.count_for_user(socket.assigns.owner.id))}
    else
      _ -> {:noreply, put_flash(socket, :error, "Couldn't post that tiding.")}
    end
  end

  def handle_event("post_images", %{"title" => title}, socket) do
    if socket.assigns.is_owner do
      uploaded =
        consume_uploaded_entries(socket, :images, fn %{path: path}, _entry ->
          with {:ok, processed_path, byte_size} <- ImageProcessor.process(path),
               {:ok, url} <- Storage.put(processed_path, image_key(), "image/jpeg") do
            File.rm(processed_path)
            {:ok, %{url: url, byte_size: byte_size}}
          end
        end)

      case uploaded do
        [] ->
          {:noreply, put_flash(socket, :error, "Choose at least one image.")}

        images ->
          case Posts.create_image_post(socket.assigns.owner.id, %{"title" => title}, images) do
            {:ok, _post} ->
              {:noreply,
               socket
               |> assign(:composer, nil)
               |> assign_posts()
               |> assign(:post_count, Posts.count_for_user(socket.assigns.owner.id))}

            {:error, _reason} ->
              {:noreply, put_flash(socket, :error, "Couldn't post those images.")}
          end
      end
    else
      {:noreply, socket}
    end
  end

  defp image_key, do: "posts/images/#{Ecto.UUID.generate()}.jpg"
  defp avatar_key, do: "profiles/avatars/#{Ecto.UUID.generate()}.jpg"
  defp cover_key, do: "profiles/covers/#{Ecto.UUID.generate()}.jpg"

  def handle_progress(:avatar, entry, socket) do
    if entry.done? and socket.assigns.is_owner do
      {:noreply, put_profile_image(socket, :avatar, entry, :avatar_url, avatar_key())}
    else
      {:noreply, socket}
    end
  end

  def handle_progress(:cover, entry, socket) do
    if entry.done? and socket.assigns.is_owner do
      {:noreply, put_profile_image(socket, :cover, entry, :cover_url, cover_key())}
    else
      {:noreply, socket}
    end
  end

  def handle_progress(_upload, _entry, socket), do: {:noreply, socket}

  defp put_profile_image(socket, upload_name, entry, field, key) do
    url =
      consume_uploaded_entry(socket, entry, fn %{path: path} ->
        with {:ok, processed_path, _byte_size} <- ImageProcessor.process(path),
             {:ok, url} <- Storage.put(processed_path, key, "image/jpeg") do
          File.rm(processed_path)
          {:ok, url}
        end
      end)

    case Profiles.update_profile(socket.assigns.profile, %{Atom.to_string(field) => url}) do
      {:ok, profile} ->
        assign(socket, :profile, profile)

      {:error, _changeset} ->
        put_flash(socket, :error, "Couldn't save that #{upload_name} image.")
    end
  end

  @impl true
  def handle_info({:stats_updated, _user_id}, socket) do
    {:noreply, assign_stats(socket, socket.assigns.owner.id, current_viewer(socket))}
  end

  def handle_info({:gathering_live_notification, gathering_id, broadcaster_name, title}, socket) do
    banner = %{id: gathering_id, broadcaster_name: broadcaster_name, title: title}
    {:noreply, assign(socket, :live_now, [banner | socket.assigns.live_now])}
  end

  defp current_viewer(socket),
    do: socket.assigns.current_scope && socket.assigns.current_scope.user

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} active={:profile}>
      <div class="mx-auto max-w-2xl">
        <div
          :if={@profile.cover_url || @is_owner}
          class="relative h-36 sm:h-52 rounded-lg overflow-hidden bg-sunken group/cover"
        >
          <img
            :if={@profile.cover_url}
            src={@profile.cover_url}
            class="absolute inset-0 w-full h-full object-cover"
          />
          <form :if={@is_owner} id="cover-form" phx-change="validate_cover">
            <label class="btn btn-sm absolute right-3 bottom-3 bg-surface!">
              <.icon name="hero-camera" /> Change cover
              <.live_file_input upload={@uploads.cover} class="sr-only" />
            </label>
          </form>
        </div>

        <header class="pt-5 pb-6 space-y-4">
          <div class="flex items-end justify-between gap-4">
            <div class="relative shrink-0">
              <.avatar
                avatar_url={@profile.avatar_url}
                display_name={@profile.display_name}
                size="size-20 sm:size-24"
              />
              <form :if={@is_owner} id="avatar-form" phx-change="validate_avatar">
                <label
                  class="btn btn-icon rounded-full absolute -right-2 -bottom-1 bg-surface!"
                  title="Change photo"
                >
                  <.icon name="hero-camera" />
                  <.live_file_input upload={@uploads.avatar} class="sr-only" />
                </label>
              </form>
            </div>

            <div :if={!@is_owner} class="shrink-0">
              <button :if={!@clinging?} phx-click="cling" class="btn btn-primary">Cling</button>
              <button :if={@clinging?} phx-click="uncling" class="btn">Clinging</button>
            </div>
            <button
              :if={@is_owner}
              type="button"
              phx-click={show_modal("edit-profile-modal")}
              class="btn btn-sm"
            >
              <.icon name="hero-pencil-square" /> Edit Profile
            </button>
          </div>

          <div class="min-w-0">
            <h1 class="title">{@profile.display_name}</h1>
            <p :if={@is_owner} class="meta break-all">{@owner.email}, only you can see this</p>
          </div>
          <p :if={@profile.tagline not in [nil, ""]} class="font-serif italic text-xl text-red">
            {@profile.tagline}
          </p>
          <p
            :if={@profile.bio not in [nil, ""]}
            class="leading-relaxed text-ink-2 whitespace-pre-line"
            phx-no-format
          >{@profile.bio}</p>
        </header>

        <div class="grid grid-cols-4 gap-3 border-y border-rule">
          <.stat count={@post_count} label="Posts" />
          <.stat count={@gathering_count} label="Gatherings" />
          <.stat
            count={@clinger_count}
            label="Clingers"
            navigate={~p"/profile/#{@owner.id}/clingers"}
          />
          <.stat count={@cling_count} label="Clings" navigate={~p"/profile/#{@owner.id}/clings"} />
        </div>

        <div :if={@is_owner} class="grid grid-cols-2 sm:grid-cols-4 gap-2 pt-5">
          <.action_pill
            icon="hero-microphone"
            label="Start Gathering"
            phx-click={JS.navigate(~p"/gatherings/new")}
          />
          <.action_pill
            icon="hero-photo"
            label="Upload Image"
            phx-click="open_composer"
            phx-value-kind="image"
          />
          <.action_pill
            icon="hero-megaphone"
            label="Tidings"
            phx-click="open_composer"
            phx-value-kind="tiding"
          />
          <.action_pill
            icon="hero-signal"
            label="Join Gathering"
            phx-click={JS.navigate(~p"/gatherings")}
          />
        </div>

        <div class="pt-6 space-y-5">
          <div :if={@live_now != []} class="space-y-2">
            <.link
              :for={banner <- @live_now}
              navigate={~p"/gatherings/#{banner.id}"}
              class="note note-alert block"
            >
              <span class="live">Live</span>
              <span class="block font-semibold truncate">
                {banner.broadcaster_name} is live now: {banner.title}
              </span>
            </.link>
          </div>

          <div :if={@is_owner || @posts != []} class="flex items-center gap-3 overflow-x-auto py-1">
            <.new_post_circle :if={@is_owner} phx-click="open_composer" phx-value-kind="tiding" />
            <.post_circle
              :for={post <- Enum.take(@posts, 8)}
              post={post}
              navigate={~p"/posts/#{post.id}"}
            />
          </div>

          <form :if={@composer == :tiding} phx-submit="post_tiding" class="panel space-y-3">
            <label class="block">
              <span class="heading block mb-3">New tiding</span>
              <textarea
                name="tiding[body]"
                class="field"
                placeholder="What do you want to share with your clings today?"
                rows="4"
                required
              ></textarea>
            </label>
            <div class="flex justify-end gap-2">
              <button type="button" phx-click="close_composer" class="btn btn-quiet btn-sm">
                Cancel
              </button>
              <button type="submit" class="btn btn-primary btn-sm">Publish</button>
            </div>
          </form>

          <form
            :if={@composer == :image}
            phx-submit="post_images"
            phx-change="validate_images"
            id="image-upload-form"
            class="panel space-y-3"
          >
            <h2 class="heading">New photo set</h2>
            <.live_file_input upload={@uploads.images} class="field text-sm" />

            <div :for={entry <- @uploads.images.entries} class="flex items-center gap-3">
              <.live_img_preview entry={entry} class="h-12 w-12 object-cover rounded-md shrink-0" />
              <progress value={entry.progress} max="100" class="flex-1 h-2 accent-red">
                {entry.progress}%
              </progress>
              <button
                type="button"
                phx-click="cancel_upload"
                phx-value-ref={entry.ref}
                class="btn btn-quiet btn-icon"
                aria-label="Remove photo"
              >
                <.icon name="hero-x-mark" />
              </button>
            </div>

            <input type="text" name="title" placeholder="Caption (optional)" class="field" />

            <div class="flex justify-end gap-2">
              <button type="button" phx-click="close_composer" class="btn btn-quiet btn-sm">
                Cancel
              </button>
              <button type="submit" class="btn btn-primary btn-sm">Publish photos</button>
            </div>
          </form>

          <div :if={@posts != []} class="rows">
            <.post_row :for={post <- @posts} post={post} navigate={~p"/posts/#{post.id}"} />
          </div>

          <p :if={@posts == []} class="meta py-10 border-y border-rule">No posts yet.</p>
        </div>
      </div>

      <.modal :if={@is_owner} id="edit-profile-modal">
        <h3 class="heading pb-4 pr-8">Edit Profile</h3>
        <.form
          for={@profile_form}
          id="edit-profile-form"
          phx-change="validate_profile"
          phx-submit="save_profile"
          class="space-y-4"
        >
          <.input field={@profile_form[:display_name]} type="text" label="Display Name" required />
          <.input
            field={@profile_form[:tagline]}
            type="text"
            label="Tagline"
            placeholder="A short line under your name"
          />
          <.input
            field={@profile_form[:bio]}
            type="textarea"
            label="Bio"
            placeholder="Tell people about yourself"
            rows="4"
          />
          <div class="flex justify-end gap-2">
            <button
              type="button"
              phx-click={hide_modal("edit-profile-modal")}
              class="btn btn-quiet btn-sm"
            >
              Cancel
            </button>
            <button type="submit" phx-disable-with="Saving..." class="btn btn-primary btn-sm">
              Save changes
            </button>
          </div>
        </.form>
      </.modal>
    </Layouts.app>
    """
  end
end
