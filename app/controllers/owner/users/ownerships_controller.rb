class Owner::Users::OwnershipsController < ApplicationController
  include OwnerOnly

  def create
    heir = User.find(params[:user_id])
    raise ActiveRecord::RecordNotFound unless Current.user.hand_over_to(heir)

    PasswordsMailer.reset(heir).deliver_later unless heir.password_digest?
    leave_or_stay heir
  end

  private
    # With SSO on, no password opens postie for the one who was the owner.
    def leave_or_stay(heir)
      if Current.user.under_sso?
        terminate_session
        redirect_to new_session_path, status: :see_other,
          notice: "#{heir.name} is the owner now. From now on you sign in with SSO."
      else
        redirect_to account_path, status: :see_other, notice: "#{heir.name} is the owner now."
      end
    end
end
