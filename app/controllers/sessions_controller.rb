class SessionsController < ApplicationController
  layout "signed_out"
  allow_unauthenticated_access only: %i[ new create ]
  skip_before_action :enter_project
  rate_limit to: 10, within: 3.minutes, only: :create, with: -> { redirect_to new_session_path, alert: "Try again later." }

  # Back leads here too.
  def new
    return unless authenticated?

    flash.keep
    redirect_to root_path
  end

  def create
    if session = sign_in_with_password
      user = session.user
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
    # The check of the password is slow, so it stands outside of the transaction. Meanwhile, the password can change, or the
    # user can be deactivated. A user under SSO is refused with the same words as a wrong password.
    def sign_in_with_password
      user = User.active.with_password.authenticate_by(params.permit(:email_address, :password))
      return if user.nil? || user.under_sso?

      User.transaction do
        still_the_same = User.active.lock.find_by(user.slice(:id, :password_digest))
        start_new_session_for(still_the_same, signed_in_with: :password) if still_the_same
      end
    end
end
