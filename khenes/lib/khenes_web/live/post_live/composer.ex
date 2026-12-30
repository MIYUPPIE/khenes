defmodule KhenesWeb.PostLive.Composer do
  @moduledoc """
  Where something new is made: words, photos or a voice recording. One line until
  it is needed.

  What someone has made so far outlives a dropped connection: words are kept in
  their browser (the `Draft` hook), a recording is handed over again
  (`voice_recorder.js`), and the form they had open is opened again (`reopen/1`).

  The new post comes back to the page like everyone else's, through the feed
  topic, so this only has to close.
  """

  use KhenesWeb, :live_component

  alias Khenes.Posts
  alias Khenes.Posts.{ImageProcessor, Storage, VoiceProcessor}

  @kinds ~w(tiding voice photos)

  @doc "For `mount/3`: what this browser had open when it lost its connection."
  def reopen(socket) do
    kind = Phoenix.LiveView.connected?(socket) && get_connect_params(socket)["composing"]
    if kind in @kinds, do: kind
  end

  @impl true
  def mount(socket) do
    {:ok,
     socket
     |> assign(error: nil, step: "idle", body: "", title: "")
     |> allow_upload(:images,
       accept: ~w(.jpg .jpeg .png .webp),
       max_entries: 5,
       max_file_size: 25_000_000,
       auto_upload: true
     )
     |> allow_upload(:voice,
       accept: ~w(audio/*),
       max_entries: 1,
       max_file_size: 20_000_000,
       auto_upload: true
     )}
  end

  @impl true
  def update(assigns, socket) do
    {open, assigns} = Map.pop(assigns, :open)
    {:ok, socket |> assign(assigns) |> assign_new(:kind, fn -> open end)}
  end

  @impl true
  def handle_event("open", %{"kind" => kind}, socket) when kind in @kinds,
    do: {:noreply, assign(socket, kind: kind, error: nil)}

  def handle_event("close", _params, socket), do: {:noreply, close(socket)}

  # ── Words ─────────────────────────────────────────────────────────────

  def handle_event("post_tiding", %{"tiding" => %{"body" => body}}, socket) do
    socket = assign(socket, :body, body)

    case Posts.create_tiding(socket.assigns.viewer.id, %{"body" => body}) do
      {:ok, _post} ->
        {:noreply, socket |> close() |> push_event("published", %{draft: draft(socket.assigns)})}

      {:error, _changeset} ->
        failed(socket, "That couldn't be published. Make sure it isn't empty or too long.")
    end
  end

  # ── Photos ────────────────────────────────────────────────────────────

  # Any change to the photos or the voice form. What was typed is kept here,
  # because drawing the form again would empty a field that says nothing.
  def handle_event("change", params, socket),
    do: {:noreply, assign(socket, error: nil, title: params["title"] || socket.assigns.title)}

  def handle_event("remove", %{"ref" => ref}, socket),
    do: {:noreply, cancel_upload(socket, :images, ref)}

  def handle_event("post_images", %{"title" => title}, socket) do
    case uploaded_entries(socket, :images) do
      {[_ | _], []} ->
        images = consume_uploaded_entries(socket, :images, &store_image/2)

        if :unreadable in images do
          for %{url: url} <- images, do: Storage.delete(url)
          failed(socket, "One of those files isn't a picture we can read. Choose them again.")
        else
          socket.assigns.viewer.id
          |> Posts.create_image_post(%{"title" => title}, images)
          |> published(socket, :images)
        end

      {[], []} ->
        failed(socket, "Choose at least one photo.")

      {_, [_ | _]} ->
        failed(socket, "Your photos are still on their way. Try again in a moment.")
    end
  end

  # ── Voice ─────────────────────────────────────────────────────────────

  # Where the recorder in the browser is: idle, live or review. Anything before
  # review means an earlier recording is no longer wanted.
  def handle_event("recorder", %{"step" => step}, socket) do
    socket =
      if step == "review",
        do: socket,
        else: drop_uploads(socket, :voice)

    {:noreply, assign(socket, step: step, error: nil)}
  end

  def handle_event("post_voice", %{"title" => title}, socket) do
    case uploaded_entries(socket, :voice) do
      {[_], []} ->
        user_id = socket.assigns.viewer.id

        [result] =
          consume_uploaded_entries(socket, :voice, fn %{path: path}, _entry ->
            {:ok, Posts.create_voice_post(user_id, %{"title" => String.trim(title)}, path)}
          end)

        published(result, socket, :voice)

      _ ->
        failed(socket, "Your recording is still on its way. Try again in a moment.")
    end
  end

  defp store_image(%{path: path}, _entry) do
    with {:ok, processed, byte_size} <- ImageProcessor.process(path),
         {:ok, url} <-
           Storage.put(processed, "posts/images/#{Ecto.UUID.generate()}.jpg", "image/jpeg") do
      File.rm(processed)
      {:ok, %{url: url, byte_size: byte_size}}
    else
      _ -> {:ok, :unreadable}
    end
  end

  defp published({:ok, _post}, socket, used), do: {:noreply, close(socket, used)}

  defp published({:error, :unreadable}, socket, _used),
    do:
      failed(socket, "There was no sound in that recording. Check your microphone and try again.")

  defp published({:error, _changeset}, socket, _used),
    do: failed(socket, "That couldn't be published. Make sure the title isn't too long.")

  defp failed(socket, why), do: {:noreply, assign(socket, :error, why)}

  # `used` are the files that have just been published. They are on their way out
  # already and cannot be cancelled.
  defp close(socket, used \\ nil) do
    [:images, :voice]
    |> List.delete(used)
    |> Enum.reduce(socket, &drop_uploads(&2, &1))
    |> assign(kind: nil, step: "idle", error: nil, body: "", title: "")
  end

  defp drop_uploads(socket, name) do
    Enum.reduce(socket.assigns.uploads[name].entries, socket, fn entry, socket ->
      cancel_upload(socket, name, entry.ref)
    end)
  end

  # ── Render ────────────────────────────────────────────────────────────

  @impl true
  def render(assigns) do
    ~H"""
    <div id="composer" data-composing={@kind} class="panel p-4!">
      <div :if={!@kind} class="flex items-center gap-2 sm:gap-3">
        <.avatar
          avatar_url={@viewer.profile.avatar_url}
          display_name={@viewer.profile.display_name}
          size="size-10"
        />
        <button
          type="button"
          id="compose"
          data-compose
          phx-click="open"
          phx-value-kind="tiding"
          phx-target={@myself}
          class="flex-1 min-w-0 min-h-11 px-3 text-left text-ink-2 truncate rounded-md cursor-pointer hover:bg-sunken"
        >
          Share a tiding
        </button>
        <button
          :for={
            {kind, icon, name} <- [
              {"voice", "hero-microphone", "Record your voice"},
              {"photos", "hero-photo", "Share photos"}
            ]
          }
          type="button"
          id={"compose-#{kind}"}
          phx-click="open"
          phx-value-kind={kind}
          phx-target={@myself}
          class="btn btn-quiet btn-icon-lg"
          title={name}
          aria-label={name}
        >
          <.icon name={icon} class="size-5" />
        </button>
      </div>

      <div :if={@kind}>
        <div class="flex items-center justify-between gap-4">
          <div class="flex gap-2" role="group" aria-label="What to share">
            <button
              :for={{kind, name} <- [{"tiding", "Words"}, {"voice", "Voice"}, {"photos", "Photos"}]}
              type="button"
              phx-click="open"
              phx-value-kind={kind}
              phx-target={@myself}
              class="chip"
              aria-pressed={to_string(@kind == kind)}
            >
              {name}
            </button>
          </div>
          <button
            type="button"
            id="close-composer"
            phx-click="close"
            phx-target={@myself}
            class="btn btn-quiet btn-icon"
            aria-label="Close"
          >
            <.icon name="hero-x-mark" class="size-5" />
          </button>
        </div>

        <%= case @kind do %>
          <% "tiding" -> %>
            {words_form(assigns)}
          <% "voice" -> %>
            {voice_form(assigns)}
          <% "photos" -> %>
            {photos_form(assigns)}
        <% end %>

        <p :if={@error} id="composer-error" class="note note-alert mt-4" role="alert">{@error}</p>
      </div>
    </div>
    """
  end

  defp words_form(assigns) do
    ~H"""
    <form id="tiding-form" phx-submit="post_tiding" phx-target={@myself} class="mt-4">
      <textarea
        id="tiding-body"
        name="tiding[body]"
        phx-hook="Draft"
        data-draft={draft(assigns)}
        data-counter="tiding-left"
        placeholder="Share a tiding"
        aria-label="Share a tiding"
        maxlength="5000"
        rows="3"
        required
        class="w-full font-serif text-xl leading-relaxed bg-transparent resize-none focus:outline-none placeholder:text-ink-3"
      >{@body}</textarea>
      <div class="mt-3 pt-3 border-t border-rule flex items-center justify-end gap-4">
        <span id="tiding-left" phx-update="ignore" class="meta tabular-nums"></span>
        <button type="submit" class="btn btn-primary" phx-disable-with="Publishing…">Publish</button>
      </div>
    </form>
    """
  end

  # Someone else may use this browser next.
  defp draft(%{viewer: viewer}), do: "tiding:#{viewer.id}"

  defp voice_form(assigns) do
    assigns =
      assign(assigns,
        most: VoiceProcessor.max_seconds(),
        entry: List.first(assigns.uploads.voice.entries),
        problem:
          assigns.uploads.voice.entries
          |> Enum.flat_map(&upload_errors(assigns.uploads.voice, &1))
          |> List.first()
      )

    ~H"""
    <form
      id="voice-form"
      phx-submit="post_voice"
      phx-change="change"
      phx-target={@myself}
      class="mt-4"
    >
      <div
        id="voice-recorder"
        phx-hook="VoiceRecorder"
        phx-target={@myself}
        phx-update="ignore"
        data-max={@most}
        data-target={@myself}
        class="well py-6 text-center space-y-4"
      >
        <canvas data-rec="wave" class="block w-full h-16" hidden></canvas>
        <p data-rec="time" class="font-serif text-2xl tabular-nums" hidden></p>
        <div data-rec="idle">
          <button type="button" data-rec="start" class="btn btn-primary btn-lg">
            <.icon name="hero-microphone" class="size-5" /> Start recording
          </button>
          <p class="meta mt-3">Up to {div(@most, 60)} minutes. You can listen before you publish.</p>
        </div>
        <div data-rec="live" hidden>
          <button type="button" data-rec="stop" class="btn btn-primary btn-lg">
            <.icon name="hero-stop-solid" class="size-5" /> Stop
          </button>
        </div>
        <div data-rec="review" class="flex flex-wrap justify-center gap-2" hidden>
          <button type="button" data-rec="replay" data-state="idle" class="btn">
            <span class="state-idle">Listen</span>
            <span class="state-playing">Pause</span>
          </button>
          <button type="button" data-rec="discard" class="btn btn-quiet">Start again</button>
        </div>
        <p data-rec="note" class="text-sm text-red" role="alert" hidden></p>
      </div>
      <.live_file_input upload={@uploads.voice} class="hidden" />

      <div :if={@step == "review"} class="mt-4 space-y-4">
        <label class="block">
          <span class="label">Title</span>
          <input
            type="text"
            id="voice-title"
            name="title"
            value={@title}
            maxlength="200"
            autocomplete="off"
            placeholder="What is it about?"
            class="field"
          />
        </label>
        <div class="flex items-center justify-end gap-4">
          <span :if={@problem} class="text-sm text-red">{upload_problem(@problem)}</span>
          <span :if={@entry && !@entry.done? && !@problem} class="meta tabular-nums">
            Uploading, {@entry.progress}%
          </span>
          <button
            type="submit"
            class="btn btn-primary"
            disabled={!(@entry && @entry.done?)}
            phx-disable-with="Publishing…"
          >
            Publish
          </button>
        </div>
      </div>
    </form>
    """
  end

  defp photos_form(assigns) do
    entries = assigns.uploads.images.entries

    assigns =
      assign(assigns,
        entries: entries,
        room: assigns.uploads.images.max_entries - length(entries),
        ready?: entries != [] and Enum.all?(entries, &(&1.done? and &1.valid?))
      )

    ~H"""
    <form
      id="image-upload-form"
      phx-submit="post_images"
      phx-change="change"
      phx-target={@myself}
      class="mt-4"
      phx-drop-target={@uploads.images.ref}
    >
      <div class="grid grid-cols-3 sm:grid-cols-5 gap-2">
        <figure :for={entry <- @entries} class="relative">
          <.live_img_preview
            entry={entry}
            alt={entry.client_name}
            class="aspect-square w-full object-cover rounded-md bg-sunken"
          />
          <button
            type="button"
            phx-click="remove"
            phx-value-ref={entry.ref}
            phx-target={@myself}
            class="absolute top-1.5 right-1.5 size-7 rounded-full bg-black/70 text-white flex items-center justify-center cursor-pointer"
            aria-label={"Remove #{entry.client_name}"}
          >
            <.icon name="hero-x-mark" class="size-4" />
          </button>
          <progress
            :if={!entry.done?}
            value={entry.progress}
            max="100"
            class="mt-1.5 block w-full h-1 accent-red"
            aria-label={"Uploading #{entry.client_name}"}
          >{entry.progress}%</progress>
          <figcaption
            :for={problem <- upload_errors(@uploads.images, entry)}
            class="mt-1 text-xs text-red"
          >
            {upload_problem(problem)}
          </figcaption>
        </figure>

        <label class={[
          "aspect-square rounded-md border border-dashed border-rule-strong flex flex-col items-center justify-center gap-1.5 text-center text-sm text-ink-2 cursor-pointer hover:border-ink hover:text-ink has-focus-visible:outline-2 has-focus-visible:outline-red",
          @entries == [] && "col-span-full aspect-auto! py-10",
          @room <= 0 && "hidden"
        ]}>
          <.icon name="hero-photo" class="size-6" />
          <span>{if @entries == [], do: "Choose up to five photos, or drop them here", else: "Add"}</span>
          <.live_file_input upload={@uploads.images} class="sr-only" />
        </label>
      </div>
      <p :for={problem <- upload_errors(@uploads.images)} class="mt-2 text-sm text-red">
        {upload_problem(problem)}
      </p>

      <div :if={@entries != []} class="mt-4 space-y-4">
        <label class="block">
          <span class="label">Caption</span>
          <input
            type="text"
            id="photo-caption"
            name="title"
            value={@title}
            maxlength="200"
            autocomplete="off"
            placeholder="Say something about them"
            class="field"
          />
        </label>
        <div class="flex justify-end">
          <button
            type="submit"
            class="btn btn-primary"
            disabled={!@ready?}
            phx-disable-with="Publishing…"
          >
            {if @ready?, do: "Publish", else: "Uploading…"}
          </button>
        </div>
      </div>
    </form>
    """
  end

  defp upload_problem(:too_large), do: "That file is too large."
  defp upload_problem(:too_many_files), do: "Five photos at most."
  defp upload_problem(:not_accepted), do: "That kind of file can't be used here."
  defp upload_problem(_), do: "That didn't upload. Remove it and try again."
end
