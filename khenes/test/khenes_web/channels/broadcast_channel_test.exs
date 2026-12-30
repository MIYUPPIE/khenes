defmodule KhenesWeb.BroadcastChannelTest do
  # Not async: these change which program stands in for ffmpeg, and how long the
  # server waits for a host who is gone.
  use KhenesWeb.ChannelCase, async: false

  import Khenes.AccountsFixtures

  alias Khenes.{Gatherings, Rooms}
  alias Khenes.Media.BrowserBroadcastBridge
  alias KhenesWeb.{BroadcastChannel, UserSocket}

  setup do
    user = user_fixture()
    {:ok, gathering} = Gatherings.create_gathering(user.id, %{"title" => "Sunday service"})
    :ok = Phoenix.PubSub.subscribe(Khenes.PubSub, "gathering:#{gathering.id}")

    # A stand-in for ffmpeg that writes down what it is given.
    heard = Path.join(System.tmp_dir!(), "khenes-heard-#{gathering.id}")
    configure(:browser_broadcast_ffmpeg, "sh")
    configure(:browser_broadcast_ffmpeg_args, fn _url -> ["-c", "cat > #{heard}"] end)
    on_exit(fn -> File.rm(heard) end)

    %{user: user, gathering: gathering, heard: heard}
  end

  defp configure(key, value) do
    before = Application.fetch_env(:khenes, key)
    Application.put_env(:khenes, key, value)

    on_exit(fn ->
      case before do
        {:ok, old} -> Application.put_env(:khenes, key, old)
        :error -> Application.delete_env(:khenes, key)
      end
    end)
  end

  defp connect_as(user, gathering),
    do: connect(UserSocket, %{"token" => BroadcastChannel.broadcast_token(gathering, user)})

  defp broadcast_as(user, gathering, take \\ "take-1") do
    {:ok, socket} = connect_as(user, gathering)
    subscribe_and_join(socket, "broadcast:#{gathering.id}", %{"take" => take})
  end

  defp piece(number, data), do: {:binary, <<number::32, data::binary>>}

  defp send_pieces(socket, pieces) do
    for {number, data} <- pieces, do: push(socket, "chunk", piece(number, data))
    # The channel has handled every piece once it answers this.
    :sys.get_state(socket.channel_pid)
  end

  # The bridge is gone, and what it was given is on disk.
  defp wait_for(bridge) do
    ref = Process.monitor(bridge)
    assert_receive {:DOWN, ^ref, _, _, reason}, 3_000
    reason
  end

  # The program writes on its own time after its input closes.
  defp heard_soon(file, expected, tries \\ 100) do
    case File.read(file) do
      {:ok, ^expected} ->
        :ok

      other when tries == 0 ->
        flunk("expected #{inspect(expected)}, the recording has #{inspect(other)}")

      _ ->
        receive after: (20 -> heard_soon(file, expected, tries - 1))
    end
  end

  # What losing the connection looks like from here.
  defp drop(socket) do
    Process.unlink(socket.channel_pid)
    ref = Process.monitor(socket.channel_pid)
    Process.exit(socket.channel_pid, :kill)
    assert_receive {:DOWN, ^ref, _, _, _}
  end

  describe "who may broadcast" do
    test "the owner, once; the server says which piece comes first", context do
      assert {:ok, %{next: 0}, _socket} = broadcast_as(context.user, context.gathering)
    end

    test "nobody else, and not with a token for another room", %{user: user, gathering: gathering} do
      assert {:error, %{reason: "unauthorized"}} = broadcast_as(user_fixture(), gathering)

      {:ok, other} = Gatherings.create_gathering(user.id, %{"title" => "Other"})
      {:ok, socket} = connect_as(user, other)

      assert {:error, %{reason: "unauthorized"}} =
               subscribe_and_join(socket, "broadcast:#{gathering.id}", %{"take" => "a"})
    end

    test "nobody without a valid token" do
      assert :error = connect(UserSocket, %{"token" => "garbage"})
      assert :error = connect(UserSocket, %{})
    end

    test "not from a second tab while the first is at it", %{user: user, gathering: gathering} do
      {:ok, _reply, _socket} = broadcast_as(user, gathering)
      assert {:error, %{reason: "taken"}} = broadcast_as(user, gathering, "take-2")
    end

    test "not once it is over", %{user: user, gathering: gathering} do
      :ok = Gatherings.mark_live!(gathering.id)
      :ok = Gatherings.mark_ended!(gathering.id)
      assert {:error, %{reason: "over"}} = broadcast_as(user, gathering)
    end

    test "not into a room the server went down with: that one is ended", context do
      # What a restart leaves behind: marked live, and nothing running.
      :ok = Gatherings.mark_live!(context.gathering.id)

      assert {:error, %{reason: "over"}} = broadcast_as(context.user, context.gathering)
      assert Gatherings.get!(context.gathering.id).status == :ended
      assert_receive {:gathering_ended, _}
    end
  end

  describe "the sound" do
    test "arrives whole and in order, and finishing keeps all of it", context do
      {:ok, _reply, socket} = broadcast_as(context.user, context.gathering)
      send_pieces(socket, [{0, "the "}, {1, "last "}, {2, "words"}])

      Process.unlink(socket.channel_pid)
      push(socket, "finish", %{})
      assert wait_for(socket.assigns.bridge) == :normal
      heard_soon(context.heard, "the last words")
    end

    test "a piece sent twice counts once", context do
      {:ok, _reply, socket} = broadcast_as(context.user, context.gathering)
      send_pieces(socket, [{0, "a"}, {1, "b"}, {0, "a"}, {1, "b"}, {2, "c"}])
      BrowserBroadcastBridge.finish(socket.assigns.bridge)
      heard_soon(context.heard, "abc")
    end

    test "breaking down is told to the browser", context do
      configure(:browser_broadcast_ffmpeg, "false")
      {:ok, _reply, _socket} = broadcast_as(context.user, context.gathering)
      assert_push "broadcast_error", %{status: status}, 1_000
      assert status != 0
    end
  end

  describe "a lost connection" do
    test "the room hears of it, and the recording goes on from the missing piece", context do
      %{user: user, gathering: gathering} = context
      {:ok, _reply, socket} = broadcast_as(user, gathering)
      bridge = socket.assigns.bridge
      send_pieces(socket, [{0, "one "}, {1, "two "}])

      drop(socket)
      assert_receive {:host_away, true}, 1_000
      assert Rooms.snapshot(gathering.id).host_away?

      # The browser kept pieces 1 to 3, not knowing that 1 had arrived.
      assert {:ok, %{next: 2}, socket} = broadcast_as(user, gathering)
      assert socket.assigns.bridge == bridge
      assert_receive {:host_away, false}, 1_000

      send_pieces(socket, [{2, "three "}, {3, "four"}])
      BrowserBroadcastBridge.finish(bridge)
      heard_soon(context.heard, "one two three four")
    end

    test "that lasts too long ends the broadcast", context do
      configure(:browser_patience_ms, 50)
      {:ok, _reply, socket} = broadcast_as(context.user, context.gathering)
      bridge = socket.assigns.bridge
      send_pieces(socket, [{0, "gone"}])
      # What the broadcast is told: they were last heard now, not when the wait ended.
      Registry.register(Khenes.Media.GatheringRegistry, context.gathering.id, nil)
      drop(socket)
      assert wait_for(bridge) == :normal
      heard_soon(context.heard, "gone")
      assert_received {:off_air_since, %DateTime{}}
    end

    test "that ends in time does not", context do
      configure(:browser_patience_ms, 150)
      {:ok, _reply, socket} = broadcast_as(context.user, context.gathering)
      ref = Process.monitor(socket.assigns.bridge)
      drop(socket)
      {:ok, _reply, _socket} = broadcast_as(context.user, context.gathering)
      refute_receive {:DOWN, ^ref, _, _, _}, 300
    end
  end

  describe "ending from somewhere else" do
    test "the browser is asked for its last second", context do
      {:ok, _reply, socket} = broadcast_as(context.user, context.gathering)
      bridge = socket.assigns.bridge
      send_pieces(socket, [{0, "almost "}])

      assert BrowserBroadcastBridge.ask_to_finish(context.gathering.id)
      assert_push "finish", %{}
      Process.unlink(socket.channel_pid)
      push(socket, "chunk", piece(1, "done"))
      push(socket, "finish", %{})
      assert wait_for(bridge) == :normal
      heard_soon(context.heard, "almost done")
    end

    test "a browser that does not answer is not waited for", context do
      {:ok, _reply, socket} = broadcast_as(context.user, context.gathering)
      Process.unlink(socket.channel_pid)
      assert BrowserBroadcastBridge.ask_to_finish(context.gathering.id)
      assert wait_for(socket.assigns.bridge) == :normal
    end

    test "there may be no browser at all", %{gathering: gathering} do
      refute BrowserBroadcastBridge.ask_to_finish(gathering.id)
    end
  end
end
