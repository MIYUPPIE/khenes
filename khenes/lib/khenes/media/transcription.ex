defmodule Khenes.Media.Transcription do
  @moduledoc """
  Live-toggling captions for a running Gathering — the transcription
  analogue of `Khenes.Media.AudioEffects.update_params/3`'s live-pipeline
  push, minus the persisted-preset half (whether captions are on isn't
  something worth remembering across Gatherings the way effects
  settings are; it just defaults on every time — see
  `Khenes.Media.Audio.Transcriber`'s `enabled` option default).
  """

  alias Khenes.Media.Audio.WhisperServer

  @doc """
  Whether this server can write captions at all. Hosts are told when it cannot,
  rather than left waiting for words that never come.
  """
  @spec available?() :: boolean()
  def available? do
    Application.get_env(:khenes, :assume_captions, false) or WhisperServer.available?()
  catch
    # not started, or still loading its model
    :exit, _ -> false
  end

  @doc """
  Toggles live captioning for `gathering_id`'s running pipeline, if it
  has one right now. A no-op (not an error) when the Gathering isn't
  live — mirrors `Khenes.Media.AudioEffects.push_to_live_pipeline/2`.
  """
  @spec set_enabled(Ecto.UUID.t(), boolean()) :: :ok | :not_live
  def set_enabled(gathering_id, enabled?) when is_boolean(enabled?) do
    case Registry.lookup(Khenes.Media.GatheringRegistry, gathering_id) do
      [{pid, _}] ->
        Membrane.Pipeline.call(pid, {:set_transcription_enabled, enabled?})
        :ok

      [] ->
        :not_live
    end
  end
end
