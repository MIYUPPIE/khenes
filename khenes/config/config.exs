# This file is responsible for configuring your application
# and its dependencies with the aid of the Config module.
#
# This configuration file is loaded before any dependency and
# is restricted to this project.

# General application configuration
import Config

config :khenes, :scopes,
  user: [
    default: true,
    module: Khenes.Accounts.Scope,
    assign_key: :current_scope,
    access_path: [:user, :id],
    schema_key: :user_id,
    schema_type: :id,
    schema_table: :users,
    test_data_fixture: Khenes.AccountsFixtures,
    test_setup_helper: :register_and_log_in_user
  ]

config :khenes,
  ecto_repos: [Khenes.Repo],
  generators: [timestamp_type: :utc_datetime, binary_id: true]

# Configure the endpoint
config :khenes, KhenesWeb.Endpoint,
  url: [host: "localhost"],
  adapter: Bandit.PhoenixAdapter,
  render_errors: [
    formats: [html: KhenesWeb.ErrorHTML, json: KhenesWeb.ErrorJSON],
    layout: false
  ],
  pubsub_server: Khenes.PubSub,
  live_view: [signing_salt: "ESrBnC+H"]

# Configure LiveView
config :phoenix_live_view,
  # the attribute set on all root tags. Used for Phoenix.LiveView.ColocatedCSS.
  root_tag_attribute: "phx-r"

# Configure the mailer
#
# By default it uses the "Local" adapter which stores the emails
# locally. You can see the emails in your browser, at "/dev/mailbox".
#
# For production it's recommended to configure a different adapter
# at the `config/runtime.exs`.
config :khenes, Khenes.Mailer, adapter: Swoosh.Adapters.Local

# ExAws talks to R2/S3 over Req (not hackney) — avoids pulling in an HTTP
# client with an unpatched hackney version we don't otherwise need.
config :ex_aws,
  json_codec: Jason,
  http_client: ExAws.Request.Req

# Background jobs: waveform/replay archiving and clip building (Phases 4/5).
config :khenes, Oban,
  repo: Khenes.Repo,
  queues: [media: 5, default: 10, push: 5],
  plugins: [
    {Oban.Plugins.Cron,
     crontab: [
       {"* * * * *", Khenes.Workers.EndAbandonedRooms},
       {"* * * * *", Khenes.Workers.KeepPlans},
       {"17 3 * * *", Khenes.Workers.KeepPlans, args: %{tidy: true}}
     ]},
    # A recording that was being made when the server went down is made again.
    {Oban.Plugins.Lifeline, rescue_after: :timer.minutes(60)},
    {Oban.Plugins.Pruner, max_age: 7 * 24 * 60 * 60}
  ]

# Configure esbuild (the version is required)
config :esbuild,
  version: "0.25.4",
  khenes: [
    args:
      ~w(js/app.js js/hls.js js/audio/noise_gate_processor.js --bundle --target=es2022 --outdir=../priv/static/assets/js --external:/fonts/* --external:/images/* --alias:@=.),
    cd: Path.expand("../assets", __DIR__),
    env: %{"NODE_PATH" => [Path.expand("../deps", __DIR__), Mix.Project.build_path()]}
  ]

# Configure tailwind (the version is required)
config :tailwind,
  version: "4.3.0",
  khenes: [
    args: ~w(
      --input=assets/css/app.css
      --output=priv/static/assets/css/app.css
    ),
    cd: Path.expand("..", __DIR__),
    env: %{"NODE_PATH" => Path.expand("../deps", __DIR__)}
  ]

# Configure Elixir's Logger
config :logger, :default_formatter,
  format: "$time $metadata[$level] $message\n",
  metadata: [:request_id]

# Use Jason for JSON parsing in Phoenix
config :phoenix, :json_library, Jason

# Import environment specific config. This must remain at the bottom
# of this file so it overrides the configuration defined above.
import_config "#{config_env()}.exs"
