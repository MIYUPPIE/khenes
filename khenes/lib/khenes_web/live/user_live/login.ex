defmodule KhenesWeb.UserLive.Login do
  use KhenesWeb, :live_view

  alias Khenes.Accounts

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <div class="mx-auto w-full max-w-sm">
        <.page_header
          title="Log in"
          subtitle={@current_scope && "Reauthenticate to perform sensitive actions on your account."}
        />

        <div class="border-t border-rule pt-6">
          <div :if={local_mail_adapter?()} class="note mb-5">
            Local mail adapter. View sent emails at <.link href="/dev/mailbox" class="link">/dev/mailbox</.link>.
          </div>

          <.form
            :let={f}
            :if={@mode == :password}
            for={@form}
            id="login_form_password"
            action={~p"/users/log-in"}
            phx-submit="submit_password"
            phx-trigger-action={@trigger_submit}
            class="space-y-4"
          >
            <.input
              readonly={!!@current_scope}
              field={f[:email]}
              type="email"
              placeholder="Email address"
              autocomplete="username"
              spellcheck="false"
              required
              phx-mounted={JS.focus()}
            />
            <.input
              field={@form[:password]}
              type="password"
              placeholder="Password"
              autocomplete="current-password"
              spellcheck="false"
              required
            />
            <div class="flex justify-end -mt-2">
              <button
                type="button"
                phx-click="forgot_password"
                class="link text-sm"
              >
                Forgot password?
              </button>
            </div>
            <input type="hidden" name={@form[:remember_me].name} value="true" />
            <.button class="btn btn-primary btn-lg w-full">
              Login
            </.button>
          </.form>

          <.form
            :let={f}
            :if={@mode == :magic}
            for={@form}
            id="login_form_magic"
            phx-submit="submit_magic"
            class="space-y-4"
          >
            <p :if={@reset_intent} class="text-sm text-ink-2">
              We'll email you a secure link. Use it to log in, then set a new password from Settings.
            </p>
            <.input
              field={f[:email]}
              type="email"
              placeholder="Email address"
              autocomplete="username"
              spellcheck="false"
              required
              phx-mounted={JS.focus()}
            />
            <.button class="btn btn-primary btn-lg w-full">
              {if @reset_intent, do: "Email Me a Password Reset Link", else: "Email Me a Login Link"}
            </.button>
          </.form>

          <div class="mt-6 pt-5 border-t border-rule flex flex-col items-start gap-3">
            <button
              type="button"
              phx-click="toggle_mode"
              class="link text-sm"
            >
              <%= cond do %>
                <% @mode == :password -> %>
                  Log in with an emailed link instead
                <% @reset_intent -> %>
                  Back to password login
                <% true -> %>
                  Log in with a password instead
              <% end %>
            </button>

            <.link
              :if={!@current_scope}
              navigate={~p"/users/register"}
              class="link text-sm"
            >
              Don't have an account? Sign Up
            </.link>
          </div>
        </div>
      </div>
    </Layouts.app>
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    email =
      Phoenix.Flash.get(socket.assigns.flash, :email) ||
        get_in(socket.assigns, [:current_scope, Access.key(:user), Access.key(:email)])

    form = to_form(%{"email" => email}, as: "user")

    {:ok,
     socket
     |> assign(form: form, trigger_submit: false, mode: :password, reset_intent: false)}
  end

  @impl true
  def handle_event("toggle_mode", _params, socket) do
    {:noreply,
     socket
     |> assign(:mode, if(socket.assigns.mode == :password, do: :magic, else: :password))
     |> assign(:reset_intent, false)}
  end

  def handle_event("forgot_password", _params, socket) do
    {:noreply, assign(socket, mode: :magic, reset_intent: true)}
  end

  def handle_event("submit_password", _params, socket) do
    {:noreply, assign(socket, :trigger_submit, true)}
  end

  def handle_event("submit_magic", %{"user" => %{"email" => email}}, socket) do
    if user = Accounts.get_user_by_email(email) do
      Accounts.deliver_login_instructions(
        user,
        &magic_link_url(&1, socket.assigns.reset_intent)
      )
    end

    info =
      "If your email is in our system, you will receive instructions for logging in shortly."

    {:noreply,
     socket
     |> put_flash(:info, info)
     |> push_navigate(to: ~p"/users/log-in")}
  end

  defp magic_link_url(token, reset_intent?) do
    base = url(~p"/users/log-in/#{token}")

    if reset_intent?,
      do: base <> "?" <> URI.encode_query(return_to: "/users/settings"),
      else: base
  end

  defp local_mail_adapter? do
    Application.get_env(:khenes, Khenes.Mailer)[:adapter] == Swoosh.Adapters.Local
  end
end
