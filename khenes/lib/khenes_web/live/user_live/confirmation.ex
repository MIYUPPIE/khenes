defmodule KhenesWeb.UserLive.Confirmation do
  use KhenesWeb, :live_view

  alias Khenes.Accounts

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <div class="mx-auto w-full max-w-sm">
        <.page_header
          title="Welcome"
          subtitle={"Confirm your session to enter Khenes, #{@user.email}."}
        />

        <div class="border-t border-rule pt-6 space-y-4">
          <.form
            :if={!@user.confirmed_at}
            for={@form}
            id="confirmation_form"
            phx-mounted={JS.focus_first()}
            phx-submit="submit"
            action={~p"/users/log-in?_action=confirmed"}
            phx-trigger-action={@trigger_submit}
            class="space-y-2.5"
          >
            <input type="hidden" name={@form[:token].name} value={@form[:token].value} />
            <input type="hidden" name={@form[:return_to].name} value={@form[:return_to].value} />
            <.button
              name={@form[:remember_me].name}
              value="true"
              phx-disable-with="Confirming..."
              class="btn btn-primary btn-lg w-full"
            >
              Confirm and stay logged in
            </.button>
            <.button
              phx-disable-with="Confirming..."
              class="btn w-full"
            >
              Confirm and log in only this time
            </.button>
          </.form>

          <.form
            :if={@user.confirmed_at}
            for={@form}
            id="login_form"
            phx-submit="submit"
            phx-mounted={JS.focus_first()}
            action={~p"/users/log-in"}
            phx-trigger-action={@trigger_submit}
            class="space-y-2.5"
          >
            <input type="hidden" name={@form[:token].name} value={@form[:token].value} />
            <input type="hidden" name={@form[:return_to].name} value={@form[:return_to].value} />
            <%= if @current_scope do %>
              <.button
                phx-disable-with="Logging in..."
                class="btn btn-primary btn-lg w-full"
              >
                Log in
              </.button>
            <% else %>
              <.button
                name={@form[:remember_me].name}
                value="true"
                phx-disable-with="Logging in..."
                class="btn btn-primary btn-lg w-full"
              >
                Keep me logged in on this device
              </.button>
              <.button
                phx-disable-with="Logging in..."
                class="btn w-full"
              >
                Log me in only this time
              </.button>
            <% end %>
          </.form>

          <div
            :if={!@user.confirmed_at}
            class="note"
          >
            Tip: You can enable password login anytime in your account settings.
          </div>
        </div>
      </div>
    </Layouts.app>
    """
  end

  @impl true
  def mount(%{"token" => token} = params, _session, socket) do
    if user = Accounts.get_user_by_magic_link_token(token) do
      return_to = if params["return_to"] == "/users/settings", do: "/users/settings"
      form = to_form(%{"token" => token, "return_to" => return_to}, as: "user")

      {:ok, assign(socket, user: user, form: form, trigger_submit: false),
       temporary_assigns: [form: nil]}
    else
      {:ok,
       socket
       |> put_flash(:error, "Magic link is invalid or it has expired.")
       |> push_navigate(to: ~p"/users/log-in")}
    end
  end

  @impl true
  def handle_event("submit", %{"user" => params}, socket) do
    {:noreply, assign(socket, form: to_form(params, as: "user"), trigger_submit: true)}
  end
end
