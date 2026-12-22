module UsersHelper
  def user_status(user)
    if user.owner?
      ui_badge "Owner", tone: :info, icon: :person
    elsif user.deactivated_at?
      ui_badge "Deactivated", tone: :neutral, icon: :minus_circle
    # With SSO on, a person needs no password, unless another issuer linked them.
    elsif user.password_digest? || (user.under_sso? && user.oidc_issuer.in?([ nil, Rails.configuration.x.oidc.issuer ]))
      ui_badge "Active", tone: :success, icon: :check_circle
    else
      ui_badge "No password", tone: :info, icon: :info
    end
  end
end
