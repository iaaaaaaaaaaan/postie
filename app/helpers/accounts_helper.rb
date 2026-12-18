module AccountsHelper
  def sign_in_words(user)
    sso = user.oidc_subject? && user.oidc_issuer == Rails.configuration.x.oidc.issuer

    if sso && user.password_digest?
      "You sign in with SSO, or with your password."
    else
      sso ? "You sign in with SSO." : "You sign in with your password."
    end
  end
end
