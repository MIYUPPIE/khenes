defmodule Khenes.Media.Waveform do
  @moduledoc """
  The shape of a recording: a short list of loudness values from 0 to 100,
  drawn as the bars people scrub through.

  ffmpeg measures loudness in equal slices and prints one number per slice, so
  a two-hour Gathering costs a few hundred bytes of output rather than a
  hundred megabytes of samples in memory.
  """

  alias Khenes.Media

  @bars 160
  @rate 8_000

  @doc "Loudness bars for the audio at `path` (a file or an http address)."
  @spec bars(String.t(), pos_integer()) :: {:ok, [0..100]} | {:error, term()}
  def bars(path, count \\ @bars) do
    case Media.ffprobe_duration_ms(path) do
      ms when is_integer(ms) and ms > 0 -> measure(path, ms, count)
      _ -> {:error, :no_audio}
    end
  end

  defp measure(path, ms, count) do
    slice = max(div(ms * @rate, 1000 * count), 64)

    filter =
      "aresample=#{@rate},asetnsamples=n=#{slice}:p=0," <>
        "astats=metadata=1:reset=1:measure_perchannel=none:measure_overall=RMS_level," <>
        "ametadata=mode=print:key=lavfi.astats.Overall.RMS_level:file=-"

    args =
      ~w(-hide_banner -loglevel error -nostdin -i) ++
        [path, "-vn", "-ac", "1", "-af", filter, "-f", "null", "-"]

    case System.cmd("ffmpeg", args, stderr_to_stdout: true) do
      {out, 0} -> {:ok, out |> levels() |> Enum.take(count) |> scale()}
      {out, code} -> {:error, {:ffmpeg_failed, code, out}}
    end
  end

  defp levels(out) do
    ~r/RMS_level=(-?[\d.]+|-?inf|nan)/
    |> Regex.scan(out, capture: :all_but_first)
    |> Enum.map(fn [db] ->
      case Float.parse(db) do
        {db, _} -> :math.pow(10, db / 20)
        :error -> 0.0
      end
    end)
  end

  # Relative to the loudest slice, and eased so quiet speech is still visible.
  defp scale([]), do: []

  defp scale(levels) do
    loudest = max(Enum.max(levels), 1.0e-6)
    Enum.map(levels, &round(100 * :math.pow(&1 / loudest, 0.6)))
  end
end
