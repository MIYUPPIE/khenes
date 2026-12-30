defmodule Khenes.Repo do
  use Ecto.Repo,
    otp_app: :khenes,
    adapter: Ecto.Adapters.Postgres
end
