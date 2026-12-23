class SessionsController < ApplicationController
  layout "signed_out"
  allow_unauthenticated_access only: %i[ new create ]
  rate_limit to: 10, within: 3.minutes, only: :create, with: -> { redirect_to new_session_path, alert: "Try again later." }
  around_action ->(_, action) { User.transaction(&action) }, only: :create

  # Back leads here too, and a copy of the browser would be from before the sign-in.
  def new
    no_store
    return unless authenticated?

    flash.keep
    redirect_to root_path
  end

  def create
    if user = find_user_by_password
      session = start_new_session_for(user, signed_in_with: :password)
      OwnerMailer.signed_in(user, session.created_at, session.ip_address, session.user_agent).deliver_later if user.owner?
      redirect_to after_authentication_url
    else
      redirect_to new_session_path, alert: "Try another email address or password."
    end
  end

  def destroy
    terminate_session
    redirect_to new_session_path, status: :see_other
  end

  private
    # The check of the password is slow. Meanwhile, the password can change, or the user can be deactivated. A user under
    # SSO is refused with the same words as a wrong password.
    def find_user_by_password
      user = User.active.with_password.authenticate_by(params.permit(:email_address, :password))

      User.active.lock.find_by(user.slice(:id, :password_digest)) if user && !user.under_sso?
    end
end
