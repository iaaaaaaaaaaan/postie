class PasswordsController < ApplicationController
  layout "signed_out"
  allow_unauthenticated_access
  around_action ->(_, action) { User.transaction(&action) }, only: :update
  before_action :set_user_by_token, only: %i[ edit update ]
  rate_limit to: 10, within: 3.minutes, only: :create, name: "ip", with: -> { redirect_to new_password_path, alert: "Try again later." }
  rate_limit to: 3, within: 15.minutes, only: :create, name: "email_address",
    by: -> { User.normalize_value_for(:email_address, params.expect(:email_address)) },
    with: -> { redirect_to new_password_path, alert: "Try again later." }

  def new
  end

  # An unknown email address queues a job too. Without it, a faster response would tell that there is no user.
  def create
    user = User.active.find_by(email_address: params.expect(:email_address))
    PasswordsMailer.reset(user).deliver_later

    redirect_to new_session_path, notice: "Password link sent (if a user with that email address exists)."
  end

  def edit
  end

  def update
    @user.assign_attributes(params.expect(user: [ :password, :password_confirmation ]))

    # Nobody is signed in, but the link went to this person only.
    Current.actor = @user

    if @user.save(context: :set_password)
      @user.sessions.destroy_all
      redirect_to new_session_path(owner: (true if @user.owner?)), notice: "Password has been set."
    else
      render :edit, status: :unprocessable_content
    end
  end

  private
    # A link that went out before SSO came on works no more.
    def set_user_by_token
      @user = User.active.lock.find_by_password_reset_token(params[:token])

      if @user.nil?
        redirect_to new_password_path, alert: "Password link is invalid or has expired. Ask for a new one."
      elsif @user.under_sso?
        redirect_to new_session_path, alert: "You sign in with SSO now, so this password link works no more."
      end
    end
end
