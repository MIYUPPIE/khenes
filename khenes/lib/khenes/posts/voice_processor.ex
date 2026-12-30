defmodule Khenes.Posts.VoiceProcessor do
  @moduledoc """
  Turns whatever a browser recorded (webm on Chrome, mp4 on Safari) into the
  m4a every phone can play: mono, rumble removed, loudness evened out so one
  quiet voice note does not follow a loud one.
  """

  alias Khenes.Media
  alias Khenes.Media.Waveform

  @max_seconds 300

  @doc "Longest voice tiding, in seconds. The recorder stops itself here too."
  def max_seconds, do: @max_seconds

  @doc """
  Converts the recording at `src`. The caller owns the returned file.
  """
  def process(src) do
    dest = Path.join(System.tmp_dir!(), "khenes_voice_#{System.unique_integer([:positive])}.m4a")

    args =
      ~w(-hide_banner -loglevel error -nostdin -y -i) ++
        [src, "-vn", "-ac", "1", "-ar", "48000", "-t", to_string(@max_seconds)] ++
        ["-af", "highpass=f=70,loudnorm=I=-16:TP=-1.5:LRA=11"] ++
        ~w(-c:a aac -b:a 64k -movflags +faststart) ++ [dest]

    with {_, 0} <- System.cmd("ffmpeg", args, stderr_to_stdout: true),
         ms when is_integer(ms) and ms >= 500 <- Media.ffprobe_duration_ms(dest),
         {:ok, bars} <- Waveform.bars(dest) do
      {:ok, %{path: dest, duration_ms: ms, waveform: bars, byte_size: File.stat!(dest).size}}
    else
      _ ->
        File.rm(dest)
        {:error, :unreadable}
    end
  end
end
