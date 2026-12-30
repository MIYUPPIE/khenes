defmodule KhenesWeb.StudioComponents do
  @moduledoc """
  The host's desk (`KhenesWeb.GatheringLive.New`): the bar that says whether
  anyone can hear you, where your sound comes from, and how it is treated.

  The microphone itself is the browser's business
  (`assets/js/hooks/broadcast_panel.js`); this only lays out its controls.
  """
  use Phoenix.Component

  use Phoenix.VerifiedRoutes,
    endpoint: KhenesWeb.Endpoint,
    router: KhenesWeb.Router,
    statics: KhenesWeb.static_paths()

  alias Khenes.Gatherings
  alias Khenes.Media.Audio.{Params, Presets}
  alias Phoenix.LiveView.JS

  import KhenesWeb.CoreComponents, only: [icon: 1]
  import KhenesWeb.KhenesComponents, only: [plural: 2, share_button: 1]
  import KhenesWeb.PlanComponents, only: [moment: 1]

  @doc """
  Whether you are on the air, always in sight. Quiet paper while nobody can hear
  you, solid red from the moment they can.
  """
  attr :gathering, :map, required: true
  attr :live?, :boolean, required: true
  attr :ending?, :boolean, default: false, doc: "End was pressed; the last words are going out"
  attr :room, :map, required: true, doc: "see `KhenesWeb.GatheringLive.Room`"

  def air_bar(assigns) do
    ~H"""
    <div
      id="on-air"
      class={[
        "sticky top-(--masthead) z-20 border-b",
        if(@live?, do: "air border-transparent", else: "bg-paper border-rule")
      ]}
    >
      <div class="mx-auto max-w-5xl px-4 sm:px-6 min-h-14 py-2 flex flex-wrap items-center gap-x-6 gap-y-2 text-sm">
        <%= if @live? do %>
          <p class="flex items-center gap-2 font-semibold text-base" role="status">
            <span class="size-2.5 rounded-full bg-current"></span>
            <%= if @ending? do %>
              Finishing
            <% else %>
              <span class="unless-lost">You're live<span class="when-muted">, muted</span></span>
              <span class="when-lost">Reconnecting</span>
            <% end %>
          </p>
          <span
            id="elapsed-timer"
            phx-hook="Elapsed"
            phx-update="ignore"
            data-since={DateTime.to_unix(@gathering.started_at, :millisecond)}
            class="tabular-nums font-semibold"
            title="Time on air"
          >0:00</span>
          <%!-- On a phone the chat below says how many, and this stays one line. --%>
          <span id="listener-count" class="hidden sm:inline tabular-nums">
            <span data-count>{@room.count}</span> {plural(@room.count, "listener")}
          </span>
          <span class="hidden sm:flex items-center gap-4 tabular-nums">
            <span class="flex items-center gap-1.5" title="Hearts">
              <.icon name="hero-heart-solid" /><span data-count>{@room.hearts}</span>
            </span>
            <span class="flex items-center gap-1.5" title="Torches">
              <.icon name="hero-fire-solid" /><span data-count>{@room.torches}</span>
            </span>
          </span>
          <span :if={@ending?} id="ending" class="ml-auto">Your last words are going out…</span>
          <div :if={!@ending?} class="ml-auto flex items-center gap-2">
            <.mute_button id="air-mute" class="btn btn-sm" compact? />
            <button type="button" id="end-gathering" data-dialog-open="end-room" class="btn btn-sm">
              End <span class="hidden sm:inline -ml-1">Gathering</span>
            </button>
          </div>
        <% else %>
          <p class="flex items-center gap-2 font-semibold text-base" role="status">
            <span class="size-2.5 rounded-full border-2 border-ink-3"></span> Off air
          </p>
          <span :if={!@gathering.scheduled_for} class="hidden sm:inline text-ink-2">
            Waiting for your broadcast to start…
          </span>
          <span :if={@gathering.scheduled_for} id="due" class="text-ink-2 tabular-nums">
            Due <.moment at={@gathering.scheduled_for} as={:until} />
          </span>
          <div class="ml-auto flex items-center gap-2">
            <.share_button
              id="share-room"
              path={~p"/gatherings/#{@gathering.id}"}
              title={@gathering.title}
              label="Share the link"
            />
            <button type="button" id="discard" phx-click="discard" class="btn btn-quiet btn-sm">
              {if @gathering.scheduled_for, do: "Not yet", else: "Discard"}
            </button>
          </div>
        <% end %>
      </div>
    </div>
    """
  end

  @doc """
  Mutes this tab's own microphone. It shows only while this tab is on the air
  (`assets/js/broadcast/controls.js`), wherever it is put.
  """
  attr :id, :string, required: true
  attr :class, :any, default: "btn"
  attr :compact?, :boolean, default: false, doc: "only the icon on a phone"

  def mute_button(assigns) do
    ~H"""
    <button
      type="button"
      id={@id}
      data-mute
      phx-update="ignore"
      class={@class}
      aria-pressed="false"
      title="Mute or unmute (M)"
      hidden
    >
      <.icon name="hero-microphone-solid" class="when-off size-4" />
      <.icon name="hero-speaker-x-mark-solid" class="when-on size-4" />
      <span class={["when-off", @compact? && "max-sm:sr-only"]}>Mute</span>
      <span class={["when-on", @compact? && "max-sm:sr-only"]}>Unmute</span>
    </button>
    """
  end

  # ── Where the sound comes from ────────────────────────────────────────

  attr :gathering, :map, required: true
  attr :token, :string, required: true
  attr :live?, :boolean, required: true

  def source_panel(assigns) do
    ~H"""
    <section class="panel pt-2" aria-label="Your sound">
      <div class="tabs mb-6" role="tablist" aria-label="Where your sound comes from">
        <button
          type="button"
          id="tab-device"
          role="tab"
          aria-controls="source-device"
          aria-selected="true"
          class="tab"
          phx-click={show_source(:device)}
        >
          This device
        </button>
        <button
          type="button"
          id="tab-encoder"
          role="tab"
          aria-controls="source-encoder"
          aria-selected="false"
          class="tab"
          phx-click={show_source(:encoder)}
        >
          OBS or a mixer
        </button>
      </div>

      <div id="source-device" role="tabpanel" aria-labelledby="tab-device">
        <.microphone gathering={@gathering} token={@token} live?={@live?} />
      </div>
      <div
        id="source-encoder"
        role="tabpanel"
        aria-labelledby="tab-encoder"
        style="display: none"
      >
        <.encoder gathering={@gathering} live?={@live?} />
      </div>
    </section>
    """
  end

  # Switched in the browser, which LiveView keeps across updates: someone joining
  # never flips the host back to the other tab.
  defp show_source(which) do
    other = if which == :device, do: :encoder, else: :device

    JS.show(to: "#source-#{which}")
    |> JS.hide(to: "#source-#{other}")
    |> JS.set_attribute({"aria-selected", "true"}, to: "#tab-#{which}")
    |> JS.set_attribute({"aria-selected", "false"}, to: "#tab-#{other}")
  end

  attr :gathering, :map, required: true
  attr :token, :string, required: true
  attr :live?, :boolean, required: true

  defp microphone(assigns) do
    ~H"""
    <div
      id="browser-broadcast"
      phx-hook="BrowserBroadcast"
      phx-update="ignore"
      data-gathering-id={@gathering.id}
      data-token={@token}
      data-title={@gathering.title}
      data-live={@live? && "true"}
    >
      <div data-role="desk">
        <p data-role="advice" class="font-serif text-2xl leading-snug" aria-live="polite">
          Check your sound first. Nobody hears it but you.
        </p>

        <div class="mt-5" aria-hidden="true">
          <div data-role="level" class="meter"></div>
          <div class="meter-scale mt-2">
            <span>Quiet</span><span>Good</span><span>Too loud</span>
          </div>
        </div>

        <div class="mt-6 flex flex-wrap gap-2">
          <button type="button" data-role="start" class="btn btn-primary btn-lg">
            <.icon name="hero-microphone-solid" class="size-5" />
            <span data-role="start-label">Go live</span>
          </button>
          <button type="button" data-role="check" class="btn btn-lg">Check my microphone</button>
          <button
            type="button"
            data-role="sample"
            class="btn btn-lg"
            title="Records five seconds and plays them back to you"
            hidden
          >
            Hear yourself
          </button>
          <.mute_button id="desk-mute" class="btn btn-lg" />
        </div>
      </div>

      <p data-role="elsewhere" class="font-serif text-2xl leading-snug" hidden>
        Your sound is coming in from somewhere else: an encoder, or another tab.
      </p>
      <p data-role="error" class="note note-alert mt-4" role="alert" hidden></p>
      <p data-role="unsupported" class="note note-alert mt-4" hidden>
        This browser can't broadcast from a microphone. Use OBS or a mixer instead, on the other tab.
      </p>

      <label data-role="devices" class="block mt-6 border-t border-rule pt-5">
        <span class="label">Microphone</span>
        <select data-role="device-select" class="field"></select>
        <span class="meta block mt-1.5">
          Change it any time. While you're live, the room doesn't notice.
        </span>
      </label>
    </div>
    """
  end

  attr :gathering, :map, required: true
  attr :live?, :boolean, required: true

  defp encoder(assigns) do
    ~H"""
    <ol class="space-y-7">
      <.step number="1" title="Open the stream settings">
        In OBS that is Settings, then Stream, with the service set to Custom.
      </.step>
      <.step number="2" title="Paste these two, each into its own field">
        <div class="mt-3 space-y-4 text-ink">
          <.copy_field id="server-url-copy" label="Server" value={Gatherings.server_url()} />
          <.copy_field
            id="stream-key-copy"
            label="Stream key"
            value={@gathering.stream_key}
            secret?
            hint="Anyone who has this key can speak in your room. Keep it off your screen share."
          />
        </div>
      </.step>
      <.step number="3" title="Start streaming">
        <span :if={!@live?} id="encoder-status">
          This page turns red the moment your sound arrives.
        </span>
        <span :if={@live?} id="encoder-status" class="font-semibold text-red">
          Connected. You're live.
        </span>
      </.step>
    </ol>

    <details id="encoder-more" class="disclosure mt-7">
      <summary>One address, and the best settings</summary>
      <div class="space-y-4 pb-2">
        <p class="text-sm text-ink-2 leading-relaxed">
          Some programs (ffmpeg, Audio Hijack, hardware mixers) take the server and the key as one
          address.
        </p>
        <.copy_field
          id="ingest-url-copy"
          label="Server and key together"
          value={Gatherings.ingest_url(@gathering)}
          secret?
        />
        <p class="text-sm text-ink-2 leading-relaxed">
          For speech, set the audio to 64 kbps AAC. It stays clear, and people on mobile data can
          afford to listen to the end.
        </p>
      </div>
    </details>
    """
  end

  attr :number, :string, required: true
  attr :title, :string, required: true
  slot :inner_block, required: true

  defp step(assigns) do
    ~H"""
    <li class="flex gap-4">
      <span class="font-serif text-2xl leading-none text-red w-5 shrink-0" aria-hidden="true">
        {@number}
      </span>
      <div class="flex-1 min-w-0">
        <p class="font-semibold">{@title}</p>
        <div class="mt-1 text-sm leading-relaxed text-ink-2">{render_slot(@inner_block)}</div>
      </div>
    </li>
    """
  end

  attr :id, :string, required: true
  attr :label, :string, required: true
  attr :value, :string, required: true
  attr :secret?, :boolean, default: false
  attr :hint, :string, default: nil

  # A secret is shown as dots, so a stream key does not end up in a screenshot
  # or a screen share. Copying takes the real thing either way.
  defp copy_field(assigns) do
    ~H"""
    <div id={@id} phx-hook="Copy" phx-update="ignore">
      <div class="flex items-baseline justify-between gap-3">
        <span class="label">{@label}</span>
        <button :if={@secret?} type="button" data-reveal class="link text-xs" aria-pressed="false">
          <span class="when-off">Show</span><span class="when-on">Hide</span>
        </button>
      </div>
      <div class="flex items-stretch gap-2">
        <code
          data-secret={@secret?}
          class="flex-1 min-w-0 well py-2.5 text-xs leading-relaxed break-all"
        >{@value}</code>
        <button type="button" data-copy class="btn shrink-0 w-24" aria-label={"Copy #{@label}"}>
          <span class="when-idle">Copy</span>
          <span class="when-copied text-ok">Copied</span>
        </button>
      </div>
      <p :if={@hint} class="meta mt-1.5">{@hint}</p>
    </div>
    """
  end

  # ── How it is treated ─────────────────────────────────────────────────

  @effects [
    {"Input", nil, [{:input_gain_db, "Gain", 0.5, " dB"}]},
    {"Noise gate", [:noise_gate],
     [
       {:threshold_db, "Threshold", 1, " dB"},
       {:attack_ms, "Attack", 0.5, " ms"},
       {:release_ms, "Release", 5, " ms"},
       {:hold_ms, "Hold", 5, " ms"},
       {:range_db, "Floor", 1, " dB"}
     ]},
    {"Rumble cut", [:eq, :highpass], [{:freq, "Frequency", 5, " Hz"}, {:q, "Q", 0.05, ""}]},
    {"Low end", [:eq, :low_shelf],
     [{:freq, "Frequency", 10, " Hz"}, {:gain_db, "Gain", 0.5, " dB"}]},
    {"Middle", [:eq, :mid_peak],
     [
       {:freq, "Frequency", 10, " Hz"},
       {:gain_db, "Gain", 0.5, " dB"},
       {:q, "Q", 0.1, ""}
     ]},
    {"Presence", [:eq, :high_shelf],
     [{:freq, "Frequency", 100, " Hz"}, {:gain_db, "Gain", 0.5, " dB"}]},
    {"Compressor", [:compressor],
     [
       {:threshold_db, "Threshold", 1, " dB"},
       {:ratio, "Ratio", 0.5, ":1"},
       {:attack_ms, "Attack", 0.5, " ms"},
       {:release_ms, "Release", 5, " ms"},
       {:knee_db, "Knee", 0.5, " dB"},
       {:makeup_gain_db, "Makeup gain", 0.5, " dB"}
     ]},
    {"Reverb", [:reverb],
     [
       {:mix, "Mix", 0.01, ""},
       {:room_size, "Room size", 0.01, ""},
       {:damping, "Damping", 0.01, ""}
     ]},
    {"Limiter", [:limiter],
     [
       {:ceiling_db, "Ceiling", 0.5, " dB"},
       {:attack_ms, "Attack", 0.5, " ms"},
       {:release_ms, "Release", 5, " ms"}
     ]}
  ]

  @doc """
  A preset for most people, every control for the rest. Both can change while
  live.

  Each control's name is the path to its value (`compressor[ratio]`), so the
  form arrives in the shape `Khenes.Media.Audio.Params.merge/2` takes, which is
  also what keeps every value inside its safe range.
  """
  attr :params, :map, required: true

  def sound_panel(assigns) do
    assigns =
      assign(assigns,
        presets: Presets.all(),
        chosen: Presets.match(assigns.params),
        effects: @effects
      )

    ~H"""
    <section class="panel" aria-labelledby="sound-title">
      <h2 id="sound-title" class="heading">Sound</h2>
      <p class="text-sm text-ink-2">Pick what suits the room. Change it any time, also while live.</p>

      <div class="mt-5 grid grid-cols-2 sm:grid-cols-3 gap-2" role="group" aria-label="Presets">
        <button
          :for={preset <- @presets}
          type="button"
          id={"preset-#{preset.id}"}
          phx-click="use_preset"
          phx-value-id={preset.id}
          class="choice"
          aria-pressed={to_string(@chosen == preset)}
        >
          <span class="font-semibold">{preset.name}</span>
          <span class="meta leading-snug">{preset.hint}</span>
        </button>
      </div>

      <details id="fine-tune" class="disclosure mt-5 -mb-2">
        <summary>
          <span>Fine-tune <span :if={!@chosen} class="meta font-normal">your own settings</span></span>
        </summary>
        <form
          id="effects-form"
          phx-change="update_effect"
          class="grid sm:grid-cols-2 gap-x-10 gap-y-7 py-4"
        >
          <fieldset :for={{title, path, controls} <- @effects} class="space-y-3 min-w-0">
            <div class="flex items-center justify-between gap-3 border-b border-rule pb-2 text-sm">
              <span class="font-semibold">{title}</span>
              <span :if={path} class="inline-flex">
                <input type="hidden" name={field(path, :enabled)} value="false" />
                <input
                  type="checkbox"
                  name={field(path, :enabled)}
                  value="true"
                  checked={on?(@params, path)}
                  class="switch"
                  aria-label={title}
                />
              </span>
            </div>
            <.control
              :for={{key, label, step, unit} <- controls}
              :if={on?(@params, path)}
              name={field(path || [], key)}
              label={label}
              value={get_in(@params, (path || []) ++ [key])}
              range={Params.range((path || []) ++ [key])}
              step={step}
              unit={unit}
            />
          </fieldset>
        </form>
      </details>
    </section>
    """
  end

  attr :name, :string, required: true
  attr :label, :string, required: true
  attr :value, :float, required: true
  attr :range, :any, required: true
  attr :step, :any, required: true
  attr :unit, :string, required: true

  # The number follows the thumb at once (ui/press.js), the sound a moment later
  # when the thumb rests.
  defp control(assigns) do
    {min, max} = assigns.range
    assigns = assign(assigns, min: min, max: max, places: places(assigns.step))

    ~H"""
    <label class="block">
      <span class="flex items-center justify-between text-sm">
        <span class="text-ink-2">{@label}</span>
        <output class="tabular-nums">{:erlang.float_to_binary(@value * 1.0, decimals: @places)}{@unit}</output>
      </span>
      <input
        type="range"
        name={@name}
        value={@value}
        min={@min}
        max={@max}
        step={@step}
        data-places={@places}
        data-unit={@unit}
        phx-debounce="150"
        class="slider"
      />
    </label>
    """
  end

  defp on?(_params, nil), do: true
  defp on?(params, path), do: get_in(params, path ++ [:enabled])

  defp field([], key), do: to_string(key)
  defp field([root | rest], key), do: Enum.reduce(rest ++ [key], to_string(root), &"#{&2}[#{&1}]")

  defp places(step) when step >= 1, do: 0
  defp places(step) when step >= 0.1, do: 1
  defp places(_step), do: 2
end
