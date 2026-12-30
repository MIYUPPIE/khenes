defmodule Khenes.Media.LivePlaylistTest do
  use ExUnit.Case, async: true

  alias Khenes.Media.LivePlaylist

  # As Membrane writes it.
  defp playlist(count, opts \\ []) do
    segments =
      for n <- 0..(count - 1) do
        [
          if(n in (opts[:breaks] || []),
            do: ["#EXT-X-DISCONTINUITY", ~s(#EXT-X-MAP:URI="header_#{n}.mp4")],
            else: []
          ),
          "#EXTINF:3.989333333,",
          "audio_segment_#{n}_g2QABWF1ZGlv.m4s"
        ]
      end

    [
      "#EXTM3U",
      "#EXT-X-VERSION:7",
      "#EXT-X-TARGETDURATION:4",
      "#EXT-X-MEDIA-SEQUENCE:0",
      "#EXT-X-DISCONTINUITY-SEQUENCE:0",
      ~s(#EXT-X-MAP:URI="audio_header.mp4"),
      segments,
      if(opts[:over], do: "#EXT-X-ENDLIST", else: [])
    ]
    |> List.flatten()
    |> Enum.join("\n")
  end

  defp files(text), do: ~r/^[^#].*\.m4s$/m |> Regex.scan(text) |> List.flatten()

  test "a short one is kept as it is" do
    assert LivePlaylist.window(playlist(3)) == playlist(3) <> "\n"
  end

  test "a long one keeps its end, and says where that begins" do
    live = LivePlaylist.window(playlist(2700), 45)
    assert length(files(live)) == 45
    assert live =~ "#EXT-X-MEDIA-SEQUENCE:2655\n"
    assert hd(files(live)) =~ "segment_2655_"
    assert live =~ ~r/audio_header\.mp4"\n#EXTINF/, "with the header its segments need"
    assert byte_size(live) < 3_000
    assert byte_size(playlist(2700)) > 140_000
  end

  test "the end is still said" do
    assert LivePlaylist.window(playlist(100, over: true), 10) =~
             ~r/_99_\w+\.m4s\n#EXT-X-ENDLIST\n\z/
  end

  test "breaks that are gone are counted, and the header after them is kept" do
    live = LivePlaylist.window(playlist(100, breaks: [20, 60, 95]), 10)
    assert live =~ "#EXT-X-DISCONTINUITY-SEQUENCE:2\n"
    assert live =~ ~r/header_60\.mp4"\n#EXTINF:3\.989333333,\naudio_segment_90_/
    assert live |> String.split("#EXT-X-DISCONTINUITY\n") |> length() == 2
    refute live =~ "audio_header.mp4\"\n#EXTINF"
  end

  test "a window that starts with its own header gets no second one" do
    live = LivePlaylist.window(playlist(100, breaks: [90]), 10)
    assert ~r/#EXT-X-MAP/ |> Regex.scan(live) |> length() <= 2
    assert live =~ ~r/#EXT-X-DISCONTINUITY\n#EXT-X-MAP:URI="header_90\.mp4"\n#EXTINF/
  end

  test "a list of playlists is not one" do
    assert LivePlaylist.window("#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=82542\naudio.m3u8") == nil
  end
end
