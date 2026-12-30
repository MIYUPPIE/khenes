defmodule Khenes.Media.WaveformTest do
  use ExUnit.Case, async: true

  alias Khenes.Media.Waveform

  @moduletag :tmp_dir

  defp sound(dir, filter) do
    path = Path.join(dir, "sound.wav")
    {_, 0} = System.cmd("ffmpeg", ~w(-y -loglevel error -f lavfi -i) ++ [filter, path])
    path
  end

  test "draws loud parts taller than quiet ones", %{tmp_dir: dir} do
    # one second of silence, then one second of tone
    path = sound(dir, "aevalsrc='if(gt(t,1),0.8*sin(2*PI*440*t),0)':d=2:s=16000")

    assert {:ok, bars} = Waveform.bars(path, 20)
    assert length(bars) == 20
    assert Enum.all?(bars, &(&1 in 0..100))
    assert Enum.max(Enum.take(bars, 9)) <= 5
    assert Enum.min(Enum.take(bars, -9)) >= 90
  end

  test "a file with no sound in it is an error, not a crash", %{tmp_dir: dir} do
    path = Path.join(dir, "not-audio.webm")
    File.write!(path, "hello")
    assert {:error, _} = Waveform.bars(path)
  end
end
