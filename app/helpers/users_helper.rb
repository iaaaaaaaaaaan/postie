module UsersHelper
  def user_status(user)
    if user.deactivated_at?
      ui_badge "Deactivated", tone: :neutral, icon: :minus_circle
    elsif user.password_digest? || user.oidc_subject?
      ui_badge "Active", tone: :success, icon: :check_circle
    else
      ui_badge "No password", tone: :info, icon: :info
    end
  end
end
