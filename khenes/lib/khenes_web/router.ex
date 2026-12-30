defmodule KhenesWeb.Router do
  use KhenesWeb, :router

  import KhenesWeb.UserAuth

  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {KhenesWeb.Layouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers
    plug :fetch_current_scope_for_user
    plug KhenesWeb.Visitor
  end

  pipeline :api do
    plug :accepts, ["json"]
  end

  scope "/", KhenesWeb do
    pipe_through :browser

    get "/", PageController, :home
    get "/gatherings/:id/transcript.srt", TranscriptController, :srt
    get "/gatherings/:id/calendar.ics", CalendarController, :ics
  end

  # The service worker has no page, so it has no CSRF token either. JSON only:
  # another site cannot send that here without this one's permission.
  scope "/push", KhenesWeb do
    pipe_through :api

    post "/renew", PushController, :renew
  end

  # Enable LiveDashboard and Swoosh mailbox preview in development
  if Application.compile_env(:khenes, :dev_routes) do
    # If you want to use the LiveDashboard in production, you should put
    # it behind authentication and allow only admins to access it.
    # If your application does not have an admins-only section yet,
    # you can use Plug.BasicAuth to set up some basic authentication
    # as long as you are also using SSL (which you should anyway).
    import Phoenix.LiveDashboard.Router

    scope "/dev" do
      pipe_through :browser

      live_dashboard "/dashboard", metrics: KhenesWeb.Telemetry
      forward "/mailbox", Plug.Swoosh.MailboxPreview
    end
  end

  ## Authentication routes

  scope "/", KhenesWeb do
    pipe_through [:browser, :require_authenticated_user]

    live_session :require_authenticated_user,
      on_mount: [{KhenesWeb.UserAuth, :require_authenticated}] do
      live "/users/settings", UserLive.Settings, :edit
      live "/users/settings/confirm-email/:token", UserLive.Settings, :confirm_email
    end

    post "/users/update-password", UserSessionController, :update_password
  end

  scope "/", KhenesWeb do
    pipe_through [:browser]

    live_session :current_user,
      on_mount: [{KhenesWeb.UserAuth, :mount_current_scope}] do
      live "/users/register", UserLive.Registration, :new
      live "/users/log-in", UserLive.Login, :new
      live "/users/log-in/:token", UserLive.Confirmation, :new

      # These two need a login but live in this session all the same. Going from
      # one live_session to another reloads the page, which would stop what
      # someone is listening to and take a host off the air. The plug guards a
      # full page load; the `on_mount` in each module guards live navigation.
      scope "/" do
        pipe_through :require_authenticated_user

        live "/gatherings/new", GatheringLive.New, :new
        live "/notifications", NotificationsLive, :index
      end

      live "/feed", FeedLive, :index
      live "/gatherings", GatheringLive.Index, :index
      live "/gatherings/:id", GatheringLive.Show, :show
      live "/profile/:id", ProfileLive, :show
      live "/profile/:id/clingers", ClingsLive, :clingers
      live "/profile/:id/clings", ClingsLive, :clings
      live "/posts/:id", PostLive.Show, :show
    end

    post "/users/log-in", UserSessionController, :create
    delete "/users/log-out", UserSessionController, :delete
  end
end
