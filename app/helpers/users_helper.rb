module UsersHelper
  def user_status(user)
    if user.owner?
      ui_badge "Owner", tone: :info, icon: :person
    elsif user.deactivated_at?
      ui_badge "Deactivated", tone: :neutral, icon: :minus_circle
    elsif user.password_digest? || (user.oidc_subject? && user.oidc_issuer == Rails.configuration.x.oidc.issuer)
      ui_badge "Active", tone: :success, icon: :check_circle
    else
      ui_badge "No password", tone: :info, icon: :info
    end
  end
end
