defmodule Khenes.Media.LivePlaylist do
  @moduledoc """
  The end of a live playlist, for people who are listening now.

  The packager keeps every segment of a Gathering in its playlist, because the
  recording is made from it. A player asks for the playlist again every four
  seconds, so someone who listens for three hours would download a list that has
  grown to 2700 lines, 900 times an hour: more than the sound itself. This keeps
  the last few minutes, which stays the same few kilobytes however long the room
  goes on. Someone whose connection drops for less than that misses nothing.
  """

  # Three minutes of four-second segments.
  @segments 45

  @doc """
  The last `count` segments of an HLS media playlist, or `nil` if `text` is not
  one (a list of playlists, for instance).
  """
  @spec window(String.t(), pos_integer()) :: String.t() | nil
  def window(text, count \\ @segments) do
    if text =~ "#EXTINF", do: cut(String.split(text, "\n", trim: true), count)
  end

  defp cut(lines, count) do
    {head, rest} = Enum.split_while(lines, &(not starts_segments?(&1)))
    {segments, tail} = segments(rest)
    dropped = max(length(segments) - count, 0)
    {gone, kept} = Enum.split(segments, dropped)
    breaks = Enum.count(gone, &("#EXT-X-DISCONTINUITY" in &1))

    head =
      Enum.map(head, fn
        "#EXT-X-MEDIA-SEQUENCE:" <> n ->
          "#EXT-X-MEDIA-SEQUENCE:#{number(n) + dropped}"

        "#EXT-X-DISCONTINUITY-SEQUENCE:" <> n ->
          "#EXT-X-DISCONTINUITY-SEQUENCE:#{number(n) + breaks}"

        line ->
          line
      end)

    # The header a segment needs is named once, before the first that needs it.
    map =
      gone
      |> List.flatten()
      |> Enum.filter(&String.starts_with?(&1, "#EXT-X-MAP:"))
      |> List.last()

    kept = if map && not (kept |> List.first([]) |> has_map?()), do: [[map] | kept], else: kept

    Enum.join(head ++ List.flatten(kept) ++ tail, "\n") <> "\n"
  end

  # A segment is its address with the tags in front of it. Tags after the last
  # address belong to the playlist (#EXT-X-ENDLIST).
  defp segments(lines) do
    {segments, tail} =
      Enum.reduce(lines, {[], []}, fn line, {segments, tags} ->
        if String.starts_with?(line, "#"),
          do: {segments, [line | tags]},
          else: {[Enum.reverse([line | tags]) | segments], []}
      end)

    {Enum.reverse(segments), Enum.reverse(tail)}
  end

  defp starts_segments?(line) do
    String.starts_with?(line, ["#EXTINF", "#EXT-X-MAP:", "#EXT-X-PROGRAM-DATE-TIME"]) or
      line == "#EXT-X-DISCONTINUITY"
  end

  defp has_map?(segment), do: Enum.any?(segment, &String.starts_with?(&1, "#EXT-X-MAP:"))
  defp number(text), do: text |> String.trim() |> String.to_integer()
end
