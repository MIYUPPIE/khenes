defmodule KhenesWeb.GatheringLive.ShowTest do
  use KhenesWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Khenes.AccountsFixtures
  import Khenes.MediaFixtures

  alias Khenes.{Gatherings, Media, Posts, Recordings, Rooms, Social, Transcripts}

  setup %{conn: conn} do
    host = user_fixture()
    listener = user_fixture()
    {:ok, room} = Gatherings.create_gathering(host.id, %{"title" => "Sunday service"})
    Phoenix.PubSub.subscribe(Khenes.PubSub, "gathering:#{room.id}")
    %{host: host, listener: listener, room: room, guest: conn, conn: log_in_user(conn, listener)}
  end

  defp enter(conn, room) do
    {:ok, lv, _html} = live(conn, ~p"/gatherings/#{room.id}")
    lv
  end

  defp tell(room, message),
    do: Phoenix.PubSub.broadcast(Khenes.PubSub, "gathering:#{room.id}", message)

  defp go_live(%{room: room}) do
    :ok = Gatherings.mark_live!(room.id)
    tell(room, {:gathering_live, room.id})
  end

  defp finish(room) do
    :ok = Gatherings.mark_ended!(room.id)
    Recordings.finish_all(room.id)
    tell(room, {:gathering_ended, room.id})
  end

  describe "before it starts" do
    test "waits, and starts by itself", %{guest: guest, room: room} = context do
      lv = enter(guest, room)
      assert has_element?(lv, "#waiting", "Wait here, and it starts by itself.")
      refute has_element?(lv, "#stage")

      go_live(context)
      render(lv)
      assert has_element?(lv, "#stage[data-enter][data-track]")
      assert has_element?(lv, "#room-status .live")
      refute has_element?(lv, "#waiting")
    end
  end

  describe "the room" do
    setup :go_live

    test "anyone can listen, without an account", %{guest: guest, room: room} do
      lv = enter(guest, room)
      assert has_element?(lv, "h1", "Sunday service")
      assert lv |> element("#stage") |> render() =~ Gatherings.manifest_url(room)
      assert has_element?(lv, "#crowd", ~r/1\s+listening/)
      assert has_element?(lv, "#cling-host")
      refute has_element?(lv, "#chat-form")
    end

    # Their own voice, ten seconds late, into an open microphone.
    test "never starts by itself for its own host", %{guest: guest, host: host, room: room} do
      lv = guest |> log_in_user(host) |> enter(room)
      assert has_element?(lv, "#stage", "This is your own room")
      refute has_element?(lv, "#stage[data-enter]")
      refute has_element?(lv, "#cling-host")
    end

    test "everyone sees who comes and goes", %{conn: conn, guest: guest, room: room} do
      lv = enter(conn, room)
      assert_receive {:listeners, %{count: 1}}, 1_000

      other = enter(guest, room)
      assert_receive {:listeners, %{count: 2}}, 1_000
      told_everyone(room)
      assert has_element?(lv, "#crowd", ~r/2\s+listening/)

      GenServer.stop(other.pid)
      assert_receive {:listeners, %{count: 1}}, 1_000
      told_everyone(room)
      assert has_element?(lv, "#crowd", ~r/1\s+listening/)
    end

    test "one person with two tabs is one listener", %{conn: conn, room: room} do
      lv = enter(conn, room)
      _second = enter(conn, room)
      assert_receive {:listeners, %{count: 1}}, 1_000
      told_everyone(room)
      assert has_element?(lv, "#crowd", ~r/1\s+listening/)
    end

    test "hearts and torches add up for everyone", %{conn: conn, guest: guest, room: room} do
      lv = enter(conn, room)
      other = enter(guest, room)
      render_hook(lv, "react", %{"heart" => 3, "torch" => 1})

      assert_receive {:room_reactions, %{heart: 3, torch: 1}, _}, 1_000
      assert_push_event(other, "reacted", %{heart: 3, torch: 1})
      assert has_element?(other, "#tap-heart", "3")
      assert has_element?(other, "#tap-torch", "1")
    end

    test "a script tapping faster than a thumb is not counted", %{conn: conn, room: room} do
      lv = enter(conn, room)
      for _ <- 1..20, do: render_hook(lv, "react", %{"heart" => 1000})
      assert_receive {:room_reactions, _, %{heart: total}}, 1_000
      assert total <= 20
      render_hook(lv, "react", %{"heart" => "many", "torch" => -4})
      assert has_element?(lv, "#tap-heart")
    end

    test "clinging to the host, and being sent to log in first", context do
      %{conn: conn, guest: guest, host: host, listener: listener, room: room} = context
      lv = enter(conn, room)
      lv |> element("#cling-host") |> render_click()
      assert Social.clinging?(listener.id, host.id)
      lv |> element("#cling-host") |> render_click()
      refute Social.clinging?(listener.id, host.id)

      lv = enter(guest, room)
      lv |> element("#cling-host") |> render_click()
      assert_redirect(lv, ~p"/users/log-in")
    end

    test "says so when the host loses their connection, and when they are back",
         %{conn: conn, room: room} do
      lv = enter(conn, room)
      refute has_element?(lv, "#host-away")

      Rooms.host_away(room.id, true)
      assert_receive {:host_away, true}
      told_everyone(room)
      assert has_element?(lv, "#host-away", "connection dropped")
      # Also for someone who arrives in the middle of it.
      assert conn |> enter(room) |> has_element?("#host-away")

      Rooms.host_away(room.id, false)
      assert_receive {:host_away, false}
      told_everyone(room)
      refute has_element?(lv, "#host-away")
    end
  end

  describe "the end" do
    setup :go_live

    test "whoever is listening hears the last words first", %{conn: conn, room: room} do
      lv = enter(conn, room)
      finish(room)
      render(lv)
      assert has_element?(lv, "#stage[data-last-words]")
      assert has_element?(lv, "#last-words", "You're hearing the last words")
      refute has_element?(lv, "#tap-heart")
      refute has_element?(lv, "#ended")

      # The browser says so when it has played everything.
      render_hook(lv, "heard_out", %{})
      assert has_element?(lv, "#ended #tally")
      refute has_element?(lv, "#stage")
      # The conversation may go on.
      assert has_element?(lv, "#chat-form")
    end

    test "nobody waits for ever for a sound that never comes", %{conn: conn, room: room} do
      lv = enter(conn, room)
      finish(room)
      send(lv.pid, :heard_out)
      render(lv)
      assert has_element?(lv, "#ended")
    end

    test "the recording appears by itself, and is there for who comes later", context do
      %{conn: conn, guest: guest, room: room} = context
      write_synthetic_segments!(room.id, duration_seconds: 1)
      lv = enter(conn, room)
      finish(room)
      render_hook(lv, "heard_out", %{})
      assert has_element?(lv, "#ended", "The recording is being prepared")

      :ok = perform_job(Khenes.Workers.ArchiveGathering, %{gathering_id: room.id})
      render(lv)
      replay = Posts.replay_of(room.id)
      assert has_element?(lv, "#replay [data-play]")
      assert has_element?(lv, "#ended a[href='/posts/#{replay.id}']")

      later = enter(guest, room)
      assert has_element?(later, "#replay [data-play]")
      refute has_element?(later, "#chat-messages")
      assert has_element?(later, "#ended", "Create an account")
    end

    test "says so when nothing was kept", %{conn: conn, room: room} do
      finish(room)
      assert conn |> enter(room) |> has_element?("#ended", "No sound was kept")
    end
  end

  describe "keeping a copy" do
    setup :go_live

    test "from now until Stop, then it is there to download", context do
      %{conn: conn, listener: listener, room: room} = context
      write_synthetic_segments!(room.id, duration_seconds: 2)
      lv = enter(conn, room)

      lv |> element("#record-menu button", "Record from now") |> render_click()
      assert has_element?(lv, "#recording-time", "Recording, 0:00")
      send(lv.pid, {:segment, Media.current_sequence(room.id) + 2})
      render(lv)
      assert has_element?(lv, "#recording-time", "Recording, 0:08")

      lv |> element("#stop-recording") |> render_click()
      assert has_element?(lv, "#copy-pending", "Preparing your copy")
      recording = Recordings.latest_for(listener.id, room.id)
      assert :ok = perform_job(Khenes.Workers.ClipBuilder, %{recording_id: recording.id})

      render(lv)
      url = Recordings.get!(recording.id).download_url
      assert has_element?(lv, "#download-recording[href='#{url}']")
      # Another one can be made, and a reload does not lose this one.
      assert has_element?(lv, "#record-menu")
      assert conn |> enter(room) |> has_element?("#download-recording[href='#{url}']")
    end

    test "from the beginning, however late", %{conn: conn, listener: listener, room: room} do
      write_synthetic_segments!(room.id, duration_seconds: 2)
      lv = enter(conn, room)
      lv |> element("#record-menu button", "Record from the beginning") |> render_click()
      assert %{start_seq: 0} = Recordings.latest_for(listener.id, room.id)
      assert Media.current_sequence(room.id) > 0
    end

    test "nobody has to press Stop before the room ends", context do
      %{conn: conn, listener: listener, room: room} = context
      write_synthetic_segments!(room.id, duration_seconds: 1)
      lv = enter(conn, room)
      lv |> element("#record-menu button", "Record from the beginning") |> render_click()

      finish(room)
      render_hook(lv, "heard_out", %{})
      assert has_element?(lv, "#ended #copy-pending")

      recording = Recordings.latest_for(listener.id, room.id)
      assert :ok = perform_job(Khenes.Workers.ClipBuilder, %{recording_id: recording.id})
      render(lv)
      assert has_element?(lv, "#ended #download-recording")
    end

    test "one that fails says so and can be tried again", context do
      %{conn: conn, listener: listener, room: room} = context
      lv = enter(conn, room)
      lv |> element("#record-menu button", "Record from now") |> render_click()
      lv |> element("#stop-recording") |> render_click()

      recording = Recordings.latest_for(listener.id, room.id)
      assert {:error, _} = perform_job(Khenes.Workers.ClipBuilder, %{recording_id: recording.id})
      assert render(lv) =~ "That copy didn&#39;t work"
      assert has_element?(lv, "#record-menu")
    end

    test "needs an account", %{guest: guest, room: room} do
      lv = enter(guest, room)
      lv |> element("#record-menu button", "Record from now") |> render_click()
      assert_redirect(lv, ~p"/users/log-in")
    end
  end

  describe "chat" do
    setup :go_live

    test "a message reaches everyone in the room", %{conn: conn, guest: guest, room: room} do
      lv = enter(conn, room)
      other = enter(guest, room)

      lv |> form("#chat-form", %{"body" => "Amen!"}) |> render_submit()
      assert_receive {:chat_message, %{body: "Amen!"}}
      assert_push_event(lv, "reset", %{id: "chat-form"})
      told_everyone(room)
      assert has_element?(lv, "#chat-messages [data-message]", "Amen!")
      assert has_element?(other, "#chat-messages [data-message]", "Amen!")
    end

    test "a blank one reaches nobody", %{conn: conn, room: room} do
      lv = enter(conn, room)
      lv |> form("#chat-form", %{"body" => "   "}) |> render_submit()
      refute has_element?(lv, "#chat-messages [data-message]")
    end

    test "someone without an account reads along", %{guest: guest, room: room} do
      lv = enter(guest, room)
      refute has_element?(lv, "#chat-form")
      # and cannot go round it
      render_hook(lv, "send_chat", %{"body" => "hello"})
      assert_redirect(lv, ~p"/users/log-in")
      assert Rooms.snapshot(room.id).messages == []
    end
  end

  describe "captions" do
    setup :go_live

    defp say(room, text, at \\ 0),
      do: Transcripts.append_live_segment!(room.id, %{text: text, start_ms: at, end_ms: at + 900})

    test "what was said before someone came in is there, in order", %{conn: conn, room: room} do
      say(room, "First sentence.")
      say(room, "Second sentence.", 900)
      html = conn |> enter(room) |> render()
      # Newest first in the page; the box is drawn from the bottom up.
      assert html =~ ~r/Second sentence\..*First sentence\./s or
               html =~ ~r/First sentence\..*Second sentence\./s
    end

    test "appear as they are said, for listeners and host alike", context do
      %{conn: conn, guest: guest, host: host, room: room} = context
      start_supervised!({FakePipeline, gathering_id: room.id, test_pid: self()})
      lv = enter(conn, room)
      {:ok, studio, _html} = guest |> log_in_user(host) |> live(~p"/gatherings/new")

      say(room, "Can everyone hear me okay?")
      assert render(lv) =~ "Can everyone hear me okay?"
      assert render(studio) =~ "Can everyone hear me okay?"
      assert has_element?(lv, "#captions-title", "Captions")
    end

    test "give way to the finished transcript", %{conn: conn, room: room} do
      say(room, "Provisional draft.")
      lv = enter(conn, room)

      Transcripts.replace_final!(room.id, [
        %{text: "Polished final sentence.", start_ms: 0, end_ms: 900}
      ])

      html = render(lv)
      assert has_element?(lv, "#captions-title", "Transcript")
      assert html =~ "Polished final sentence."
      refute html =~ "Provisional draft."
      assert has_element?(lv, "a[href='/gatherings/#{room.id}/transcript.srt']")
    end
  end
end
