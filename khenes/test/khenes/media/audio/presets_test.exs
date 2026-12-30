defmodule Khenes.Media.Audio.PresetsTest do
  use ExUnit.Case, async: true

  alias Khenes.Media.Audio.{Params, Presets}

  test "every preset is complete, inside the safe ranges, and different from the others" do
    params = Enum.map(Presets.all(), & &1.params)

    for each <- params do
      assert Params.clamp(each) == each
      assert each.limiter.enabled, "nothing may go out unlimited"
    end

    assert Enum.uniq(params) == params
  end

  test "settings are recognised after a round trip through the database" do
    for preset <- Presets.all() do
      saved = preset.params |> Jason.encode!() |> Jason.decode!() |> Params.from_map()
      assert Presets.match(saved).id == preset.id
    end
  end

  test "moving one slider makes it nobody's preset" do
    assert Presets.match(Params.default()).id == :natural
    assert Presets.match(Params.merge(Params.default(), %{input_gain_db: 1.0})) == nil
  end

  test "an unknown name is nil" do
    assert Presets.get("warm").name == "Warm"
    assert Presets.get("nope") == nil
  end
end
