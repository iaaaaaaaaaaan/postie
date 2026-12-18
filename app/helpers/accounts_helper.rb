module AccountsHelper
  def sign_in_words(user)
    sso = user.oidc_subject? && user.oidc_issuer == Rails.configuration.x.oidc.issuer

    if sso && user.password_digest?
      "You sign in with SSO, or with your password."
    elsif sso
      "You sign in with SSO."
    elsif user.password_digest?
      "You sign in with your password."
    else
      "You have no password. To sign in again, ask for a link with “Forgot password?”."
    end
  end
end
