defmodule Khenes.Media.Audio.Presets do
  @moduledoc """
  Ready-made sound for people who do not want to learn what a compressor is.

  Each preset is a complete set of `Khenes.Media.Audio.Params`, so choosing one
  never leaves a leftover from the last, and `match/1` can tell which one is in
  use from the saved settings alone.
  """

  alias Khenes.Media.Audio.Params

  @presets [
    {:natural, "Natural", "Your voice, evened out", %{}},
    {:warm, "Warm", "Fuller and closer, for talks and prayer",
     %{
       eq: %{
         low_shelf: %{enabled: true, freq: 180.0, gain_db: 3.0},
         mid_peak: %{enabled: true, freq: 3000.0, gain_db: 1.5, q: 1.0},
         high_shelf: %{gain_db: 1.0}
       },
       compressor: %{threshold_db: -20.0, makeup_gain_db: 4.0}
     }},
    {:clear, "Clear", "Cuts through a noisy place",
     %{
       noise_gate: %{threshold_db: -42.0},
       eq: %{
         highpass: %{freq: 120.0},
         mid_peak: %{enabled: true, freq: 3000.0, gain_db: 3.0, q: 1.0},
         high_shelf: %{gain_db: 3.0}
       },
       compressor: %{threshold_db: -22.0, ratio: 4.0, makeup_gain_db: 5.0}
     }},
    {:music, "Music", "Keeps loud and soft, for choirs and instruments",
     %{
       noise_gate: %{enabled: false},
       eq: %{highpass: %{freq: 40.0}, high_shelf: %{enabled: false}},
       compressor: %{
         threshold_db: -16.0,
         ratio: 1.5,
         attack_ms: 25.0,
         release_ms: 250.0,
         makeup_gain_db: 1.0
       }
     }},
    {:hall, "Hall", "Adds the sound of a large room",
     %{reverb: %{enabled: true, mix: 0.18, room_size: 0.6, damping: 0.4}}},
    {:off, "Off", "Exactly what arrives, for a mixer that does it all",
     %{
       noise_gate: %{enabled: false},
       eq: %{highpass: %{enabled: false}, high_shelf: %{enabled: false}},
       compressor: %{enabled: false}
     }}
  ]

  @doc "Every preset, as `%{id: atom, name: string, hint: string, params: params}`."
  def all do
    for {id, name, hint, changes} <- @presets do
      %{id: id, name: name, hint: hint, params: Params.merge(Params.default(), changes)}
    end
  end

  @doc "The preset with this id (a string, as a button sends it), or `nil`."
  def get(id), do: Enum.find(all(), &(to_string(&1.id) == id))

  @doc "The preset these settings are, or `nil` once someone has moved a slider."
  def match(params), do: Enum.find(all(), &(&1.params == params))
end
