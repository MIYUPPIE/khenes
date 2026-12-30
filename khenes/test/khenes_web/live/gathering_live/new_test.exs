defmodule KhenesWeb.GatheringLive.NewTest do
  use KhenesWeb.ConnCase, async: true

  require Phoenix.ChannelTest

  import Phoenix.LiveViewTest
  import Khenes.AccountsFixtures
  import Khenes.MediaFixtures

  alias Khenes.{Gatherings, Posts, Social, Transcripts}
  alias Khenes.Media.Audio.{Params, Presets}
  alias Khenes.Media.AudioEffects
  alias KhenesWeb.{BroadcastChannel, UserSocket}

  setup %{conn: conn} do
    user = user_fixture()
    %{user: user, conn: log_in_user(conn, user)}
  end

  # The room a host just opened, and its page. The test hears what the room hears.
  defp open_studio(conn, title \\ "Sunday service") do
    {:ok, lv, _html} = live(conn, ~p"/gatherings/new")
    lv |> form("#new-gathering", gathering: %{title: title}) |> render_submit()
    %{gathering: gathering} = :sys.get_state(lv.pid).socket.assigns
    Phoenix.PubSub.subscribe(Khenes.PubSub, "gathering:#{gathering.id}")
    {lv, gathering}
  end

  defp tell(gathering, message),
    do: Phoenix.PubSub.broadcast(Khenes.PubSub, "gathering:#{gathering.id}", message)

  # What the pipeline does when the first sound arrives, and when the last has
  # been written.
  defp go_live(gathering) do
    :ok = Gatherings.mark_live!(gathering.id)
    tell(gathering, {:gathering_live, gathering.id})
  end

  defp finish(gathering) do
    :ok = Gatherings.mark_ended!(gathering.id)
    tell(gathering, {:gathering_ended, gathering.id})
  end

  defp token(lv),
    do: lv |> render() |> then(&Regex.run(~r/data-token="([^"]+)"/, &1)) |> Enum.at(1)

  defp assert_authorizes(token, gathering) do
    assert {:ok, socket} =
             Phoenix.ChannelTest.connect(UserSocket, %{"token" => token})

    assert {:ok, %{next: 0}, _socket} =
             Phoenix.ChannelTest.subscribe_and_join(
               socket,
               BroadcastChannel,
               "broadcast:#{gathering.id}",
               %{
                 "take" => "a"
               }
             )
  end

  describe "setting up" do
    test "shows what people will see while the title is being written", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/gatherings/new")
      assert has_element?(lv, "#preview", "Your title")

      lv |> form("#new-gathering", gathering: %{title: "Evening prayer"}) |> render_change()
      assert has_element?(lv, "#preview", "Evening prayer")
      assert Gatherings.get_active_for_user(current_user_id(lv)) == nil
    end

    test "says who gets told, and what to do when nobody would", %{conn: conn, user: user} do
      {:ok, lv, _html} = live(conn, ~p"/gatherings/new")
      assert has_element?(lv, "#reach", "Nobody clings to you yet")

      Social.cling(user_fixture().id, user.id)
      {:ok, lv, _html} = live(conn, ~p"/gatherings/new")
      assert has_element?(lv, "#reach", "1 person")

      Social.cling(user_fixture().id, user.id)
      {:ok, lv, _html} = live(conn, ~p"/gatherings/new")
      assert has_element?(lv, "#reach", "2 people")
    end

    test "opening the studio makes one room, with its key and not yet live", %{conn: conn} do
      {lv, gathering} = open_studio(conn, "  Sunday service ")

      assert %{title: "Sunday service", status: :scheduled} = Gatherings.get!(gathering.id)
      assert has_element?(lv, "#on-air", "Off air")
      assert has_element?(lv, "#stream-key-copy code", gathering.stream_key)
      assert has_element?(lv, "#title-form input[value='Sunday service']")
    end

    test "a title is needed", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/gatherings/new")
      lv |> form("#new-gathering", gathering: %{title: "   "}) |> render_submit()
      assert has_element?(lv, "#new-gathering", "can't be blank")
      refute has_element?(lv, "#studio")
    end

    test "the last Gatherings are there to look back at and to reuse", %{conn: conn, user: user} do
      {:ok, lv, _html} = live(conn, ~p"/gatherings/new")
      refute has_element?(lv, "#history")

      {:ok, past} = Gatherings.create_gathering(user.id, %{"title" => "Choir practice"})
      :ok = Gatherings.mark_live!(past.id)
      :ok = Gatherings.mark_ended!(past.id)

      {:ok, lv, _html} = live(conn, ~p"/gatherings/new")

      assert has_element?(
               lv,
               "#past-#{past.id} a[href='/gatherings/#{past.id}']",
               "Choir practice"
             )

      assert has_element?(lv, "#past-#{past.id}", "0 listeners")

      lv |> element("#past-#{past.id} button") |> render_click()
      assert has_element?(lv, "#new-gathering input[value='Choir practice']")
      assert has_element?(lv, "#preview", "Choir practice")
    end

    test "needs an account, however someone gets there" do
      conn = build_conn()
      assert {:error, {:redirect, %{to: "/users/log-in"}}} = live(conn, ~p"/gatherings/new")

      # From a page that anyone may see, without a full load.
      {:ok, lv, _html} = live(conn, ~p"/gatherings")

      assert {:error, {:redirect, %{to: "/users/log-in"}}} =
               live_redirect(lv, to: ~p"/gatherings/new")
    end
  end

  describe "where the sound comes from" do
    test "this device first, OBS or a mixer behind the other tab", %{conn: conn} do
      {lv, _gathering} = open_studio(conn)

      assert has_element?(lv, "#tab-device[aria-selected='true']", "This device")
      assert has_element?(lv, "#tab-encoder[aria-selected='false']", "OBS or a mixer")
      assert has_element?(lv, "#source-device #browser-broadcast[phx-hook='BrowserBroadcast']")
      assert has_element?(lv, "#source-encoder[style='display: none'] #stream-key-copy")
    end

    test "the microphone panel carries a token for this room, and the room's state", %{conn: conn} do
      {lv, gathering} = open_studio(conn)

      assert has_element?(lv, "#browser-broadcast select[data-role='device-select']")
      refute has_element?(lv, "#browser-broadcast[data-live]")
      assert_authorizes(token(lv), gathering)

      go_live(gathering)
      render(lv)
      assert has_element?(lv, "#browser-broadcast[data-live]")
    end

    # OBS has two fields. The combined address pasted into "Server" alone sends an
    # empty key, which the server refuses for no visible reason.
    test "server and key are separate, and the key is written in dots", %{conn: conn} do
      {lv, gathering} = open_studio(conn)

      assert has_element?(lv, "#server-url-copy[phx-hook='Copy'] code", Gatherings.server_url())
      refute has_element?(lv, "#server-url-copy", gathering.stream_key)
      assert has_element?(lv, "#stream-key-copy code[data-secret]", gathering.stream_key)

      assert has_element?(
               lv,
               "#ingest-url-copy code[data-secret]",
               Gatherings.ingest_url(gathering)
             )
    end
  end

  describe "before going live" do
    test "a room opened by mistake can be thrown away, keeping its title", %{
      conn: conn,
      user: user
    } do
      {lv, _gathering} = open_studio(conn)
      lv |> element("#discard") |> render_click()

      assert has_element?(lv, "#setup")
      assert has_element?(lv, "#new-gathering input[value='Sunday service']")
      assert Gatherings.count_for_user(user.id) == 0
    end

    test "a room that has just gone live is not thrown away", %{conn: conn} do
      {lv, gathering} = open_studio(conn)
      :ok = Gatherings.mark_live!(gathering.id)
      render_click(lv, "discard")

      assert has_element?(lv, "#studio")
      assert Gatherings.get!(gathering.id).status == :live
    end
  end

  describe "on the air" do
    test "the bar says so, and the page stays where it is", %{conn: conn} do
      {lv, gathering} = open_studio(conn)
      go_live(gathering)
      render(lv)

      assert has_element?(lv, "#on-air.air", "You're live")

      assert has_element?(
               lv,
               "#view-as-listener[target='_blank'][href='/gatherings/#{gathering.id}']"
             )

      assert has_element?(lv, "#encoder-status", "Connected")
      refute has_element?(lv, "#discard")

      since = Gatherings.get!(gathering.id).started_at |> DateTime.to_unix(:millisecond)
      assert has_element?(lv, "#elapsed-timer[phx-hook='Elapsed'][data-since='#{since}']")
    end

    test "there is no clock before", %{conn: conn} do
      {lv, _gathering} = open_studio(conn)
      refute has_element?(lv, "#elapsed-timer")
    end

    test "the title can change, a blank one is ignored", %{conn: conn} do
      {lv, gathering} = open_studio(conn)
      go_live(gathering)
      {:ok, listener, _html} = live(build_conn(), ~p"/gatherings/#{gathering.id}")

      lv |> form("#title-form", gathering: %{title: "Evening service"}) |> render_submit()
      assert Gatherings.get!(gathering.id).title == "Evening service"
      assert has_element?(listener, "h1", "Evening service")
      assert page_title(lv) =~ "On air: Evening service"

      lv |> form("#title-form", gathering: %{title: " "}) |> render_submit()
      assert has_element?(lv, "#title-form input[value='Evening service']")
    end

    test "counts listeners as they come and go", %{conn: conn} do
      {lv, gathering} = open_studio(conn)
      go_live(gathering)
      assert has_element?(lv, "#listener-count", ~r/0\s+listeners/)
      assert has_element?(lv, "#crowd", "Nobody here yet")

      {:ok, listener, _html} =
        live(log_in_user(build_conn(), user_fixture()), ~p"/gatherings/#{gathering.id}")

      assert_receive {:listeners, %{count: 1}}, 1_000
      told_everyone(gathering)
      assert has_element?(lv, "#listener-count", ~r/1\s+listener$/)
      assert has_element?(lv, "#crowd", "1 listening")

      GenServer.stop(listener.pid)
      assert_receive {:listeners, %{count: 0}}, 1_000
      told_everyone(gathering)
      assert has_element?(lv, "#listener-count", ~r/0\s+listeners/)
    end
  end

  describe "sound" do
    test "a preset sets everything and shows as chosen, also next time", %{conn: conn, user: user} do
      {lv, _gathering} = open_studio(conn)
      assert has_element?(lv, "#preset-natural[aria-pressed='true']")

      lv |> element("#preset-warm") |> render_click()
      assert has_element?(lv, "#preset-warm[aria-pressed='true']")
      assert has_element?(lv, "#preset-natural[aria-pressed='false']")
      assert Presets.match(AudioEffects.get_params(user.id)).id == :warm

      {:ok, lv, _html} = live(conn, ~p"/gatherings/new")
      assert has_element?(lv, "#preset-warm[aria-pressed='true']")
    end

    test "an unknown preset changes nothing", %{conn: conn, user: user} do
      {lv, _gathering} = open_studio(conn)
      render_click(lv, "use_preset", %{"id" => "louder"})
      assert AudioEffects.get_params(user.id) == Params.default()
    end

    test "every control is there for who wants it, and is remembered", %{conn: conn, user: user} do
      {lv, _gathering} = open_studio(conn)

      for title <- ["Noise gate", "Low end", "Compressor", "Reverb", "Limiter"],
          do: assert(has_element?(lv, "#effects-form fieldset", title))

      assert has_element?(lv, "#effects-form output", "0.0 dB")
      lv |> form("#effects-form", %{"input_gain_db" => "6.0"}) |> render_change()
      assert has_element?(lv, "#effects-form output", "6.0 dB")
      assert has_element?(lv, "#fine-tune", "your own settings")
      assert AudioEffects.get_params(user.id).input_gain_db == 6.0
    end

    test "one control leaves its neighbours alone", %{conn: conn, user: user} do
      {lv, _gathering} = open_studio(conn)
      lv |> form("#effects-form", %{"compressor" => %{"ratio" => "8.0"}}) |> render_change()

      assert has_element?(lv, "#effects-form output", "8.0:1")
      compressor = AudioEffects.get_params(user.id).compressor
      assert compressor.ratio == 8.0
      assert compressor.threshold_db == Params.default().compressor.threshold_db
    end

    # A form in a test takes "checked" from the page, so a flipped switch is sent
    # the way a browser would send it.
    test "sections switch on and off", %{conn: conn, user: user} do
      {lv, _gathering} = open_studio(conn)
      refute has_element?(lv, "input[name='reverb[mix]']")

      render_change(lv, "update_effect", %{"reverb" => %{"enabled" => "true"}})
      assert has_element?(lv, "input[name='reverb[mix]']")
      assert AudioEffects.get_params(user.id).reverb.enabled

      render_change(lv, "update_effect", %{"reverb" => %{"enabled" => "false"}})
      refute AudioEffects.get_params(user.id).reverb.enabled
    end

    test "a value outside the safe range is brought back into it", %{conn: conn, user: user} do
      {lv, _gathering} = open_studio(conn)
      lv |> form("#effects-form", %{"limiter" => %{"ceiling_db" => "50.0"}}) |> render_change()
      assert AudioEffects.get_params(user.id).limiter.ceiling_db == 0.0
    end
  end

  describe "room chat" do
    test "the host talks as the host, and the field empties", %{conn: conn} do
      {lv, gathering} = open_studio(conn)
      {:ok, listener, _html} = live(build_conn(), ~p"/gatherings/#{gathering.id}")

      lv |> form("#chat-form", %{"body" => "Welcome everyone"}) |> render_submit()
      assert_receive {:chat_message, %{body: "Welcome everyone"}}
      assert_push_event(lv, "reset", %{id: "chat-form"})
      told_everyone(gathering)
      assert has_element?(lv, "#chat-messages [data-message]", "Welcome everyone")
      assert has_element?(listener, "#chat-messages [data-message]", "Host")
    end

    test "nothing is sent for a blank message", %{conn: conn} do
      {lv, _gathering} = open_studio(conn)
      lv |> form("#chat-form", %{"body" => "   "}) |> render_submit()
      refute has_element?(lv, "#chat-messages [data-message]")
    end

    test "what a listener says is there, also after a reload", %{conn: conn} do
      {lv, gathering} = open_studio(conn)
      start_supervised!({FakePipeline, gathering_id: gathering.id, test_pid: self()})
      go_live(gathering)

      {:ok, listener, _html} =
        live(log_in_user(build_conn(), user_fixture()), ~p"/gatherings/#{gathering.id}")

      listener |> form("#chat-form", %{"body" => "Can you hear us?"}) |> render_submit()
      assert_receive {:chat_message, %{body: "Can you hear us?"}}
      told_everyone(gathering)
      assert has_element?(lv, "#chat-messages [data-message]", "Can you hear us?")

      {:ok, reloaded, _html} = live(conn, ~p"/gatherings/new")
      assert has_element?(reloaded, "#chat-messages [data-message]", "Can you hear us?")
    end
  end

  describe "captions" do
    test "the switch reaches the broadcast that is running", %{conn: conn} do
      {lv, gathering} = open_studio(conn)
      {:ok, _pid} = FakePipeline.start_link(gathering_id: gathering.id, test_pid: self())

      render_click(lv, "toggle_captions")
      assert_receive {:got_call, {:set_transcription_enabled, false}}
      render_click(lv, "toggle_captions")
      assert_receive {:got_call, {:set_transcription_enabled, true}}
    end

    test "a server that cannot write captions says so and offers no switch", %{conn: conn} do
      {lv, _gathering} = open_studio(conn)

      if Khenes.Media.Transcription.available?() do
        assert has_element?(lv, "#captions-switch[checked]")
      else
        assert has_element?(lv, "section", "Not set up on this server")
        refute has_element?(lv, "#captions-switch")
      end
    end

    test "appear as they are said, and are kept over a reload", %{conn: conn} do
      {lv, gathering} = open_studio(conn)

      Transcripts.append_live_segment!(gathering.id, %{
        text: "Testing, one two three.",
        start_ms: 0,
        end_ms: 1000
      })

      assert render(lv) =~ "Testing, one two three."
      {:ok, _lv, html} = live(conn, ~p"/gatherings/new")
      assert html =~ "Testing, one two three."
    end
  end

  describe "ending" do
    test "asks first, and says how many are listening", %{conn: conn} do
      {lv, gathering} = open_studio(conn)
      refute has_element?(lv, "#end-gathering")

      go_live(gathering)
      render(lv)
      assert has_element?(lv, "#end-gathering[data-dialog-open='end-room']", ~r/End\s+Gathering/)

      {:ok, _listener, _html} = live(build_conn(), ~p"/gatherings/#{gathering.id}")
      assert_receive {:listeners, %{count: 1}}, 1_000
      told_everyone(gathering)
      assert has_element?(lv, "#end-room", "1 person is listening")
    end

    test "waits for the last words when the sound is still coming in", %{conn: conn} do
      {lv, gathering} = open_studio(conn)
      go_live(gathering)
      {:ok, _pid} = FakePipeline.start_link(gathering_id: gathering.id, test_pid: self())

      render_click(lv, "stop_broadcast")
      assert_receive {:got_call, :stop_broadcast}

      # Still the pipeline's to end; until then nothing can be pressed twice.
      assert Gatherings.get!(gathering.id).status == :live
      assert has_element?(lv, "#ending", "Your last words are going out")
      refute has_element?(lv, "#end-gathering")

      finish(gathering)
      render(lv)
      assert has_element?(lv, "#summary", "You're off air")
    end

    test "without an encoder left it ends at once, and is archived", %{conn: conn} do
      {lv, gathering} = open_studio(conn)
      go_live(gathering)
      render_click(lv, "stop_broadcast")

      assert Gatherings.get!(gathering.id).status == :ended
      render(lv)
      assert has_element?(lv, "#summary")

      assert_enqueued(
        worker: Khenes.Workers.ArchiveGathering,
        args: %{gathering_id: gathering.id}
      )
    end
  end

  describe "afterwards" do
    test "how it went, and the recording as soon as it is ready", %{conn: conn, user: user} do
      {lv, gathering} = open_studio(conn)
      go_live(gathering)
      {:ok, _listener, _html} = live(build_conn(), ~p"/gatherings/#{gathering.id}")
      assert_receive {:listeners, %{count: 1}}, 1_000
      Social.cling(user_fixture().id, user.id)
      write_synthetic_segments!(gathering.id, duration_seconds: 1)

      finish(gathering)
      render(lv)
      assert has_element?(lv, "#tally", "listener")
      assert has_element?(lv, "#tally", "new clinger")
      assert has_element?(lv, "#recording", "Your recording is being prepared")

      :ok = perform_job(Khenes.Workers.ArchiveGathering, %{gathering_id: gathering.id})
      render(lv)
      replay = Posts.replay_of(gathering.id)
      assert has_element?(lv, "#summary-replay [data-play]")
      assert has_element?(lv, "#recording a[href='/posts/#{replay.id}']")
    end

    test "says so when nothing was heard", %{conn: conn} do
      {lv, gathering} = open_studio(conn)
      go_live(gathering)
      finish(gathering)
      render(lv)
      assert has_element?(lv, "#recording", "There was nothing to record")
    end

    test "going live again starts a new room under the same title", %{conn: conn} do
      {lv, gathering} = open_studio(conn)
      go_live(gathering)
      finish(gathering)
      render(lv)

      lv |> element("#again") |> render_click()
      lv |> form("#new-gathering") |> render_submit()
      assert has_element?(lv, "#studio")

      %{gathering: second} = :sys.get_state(lv.pid).socket.assigns
      assert second.title == gathering.title
      assert second.id != gathering.id

      # The old room has nothing more to say to this page.
      tell(gathering, {:gathering_ended, gathering.id})
      render(lv)
      assert has_element?(lv, "#studio")
    end
  end

  describe "coming back" do
    test "to a room that is open: the same one, never a second key", %{conn: conn, user: user} do
      {_lv, gathering} = open_studio(conn)

      {:ok, lv, _html} = live(conn, ~p"/gatherings/new")
      assert has_element?(lv, "#stream-key-copy code", gathering.stream_key)
      refute has_element?(lv, "#setup")
      assert Gatherings.count_for_user(user.id) == 1
      assert_authorizes(token(lv), gathering)
    end

    test "to a room that is live, with its listeners", %{conn: conn} do
      {_lv, gathering} = open_studio(conn)
      start_supervised!({FakePipeline, gathering_id: gathering.id, test_pid: self()})
      go_live(gathering)
      {:ok, _listener, _html} = live(build_conn(), ~p"/gatherings/#{gathering.id}")
      assert_receive {:listeners, %{count: 1}}, 1_000

      {:ok, lv, _html} = live(conn, ~p"/gatherings/new")
      assert has_element?(lv, "#on-air", "You're live")
      assert has_element?(lv, "#crowd", "1 listening")
    end

    test "to a room the server went down with: how it went, and its recording", c do
      {_lv, gathering} = open_studio(c.conn)
      # Marked live, and nothing running behind it: what a restart leaves.
      :ok = Gatherings.mark_live!(gathering.id)

      {:ok, lv, _html} = live(c.conn, ~p"/gatherings/new")
      assert has_element?(lv, "#summary #cut-off")
      refute has_element?(lv, "#studio")
      assert Gatherings.get!(gathering.id).status == :ended

      lv |> element("#again") |> render_click()
      assert has_element?(lv, "#setup")
    end

    # (A page that reconnects by itself shows how it went instead. LiveView
    # reports that in "_mounts", which is always 0 in tests.)
    test "after it ended: a new form", %{conn: conn} do
      {_lv, gathering} = open_studio(conn)
      go_live(gathering)
      finish(gathering)

      {:ok, lv, _html} = live(conn, ~p"/gatherings/new")
      assert has_element?(lv, "#setup")
      assert has_element?(lv, "#past-#{gathering.id}")
    end

    test "never opens someone else's room", %{conn: conn} do
      {_lv, gathering} = open_studio(conn)
      {:ok, lv, html} = live(log_in_user(build_conn(), user_fixture()), ~p"/gatherings/new")
      assert has_element?(lv, "#setup")
      refute html =~ gathering.stream_key
    end
  end

  defp current_user_id(lv), do: :sys.get_state(lv.pid).socket.assigns.user.id
end
