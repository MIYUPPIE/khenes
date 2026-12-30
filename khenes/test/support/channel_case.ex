defmodule KhenesWeb.ChannelCase do
  @moduledoc """
  This module defines the test case to be used by
  channel tests, backed by a `Phoenix.PubSub` and the
  Ecto SQL sandbox.
  """

  use ExUnit.CaseTemplate

  using do
    quote do
      import Phoenix.ChannelTest
      import KhenesWeb.ChannelCase

      @endpoint KhenesWeb.Endpoint
    end
  end

  setup tags do
    Khenes.DataCase.setup_sandbox(tags)
    :ok
  end
end
