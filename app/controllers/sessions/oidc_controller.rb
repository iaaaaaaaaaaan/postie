class Sessions::OidcController < ApplicationController
  allow_unauthenticated_access
  around_action ->(_, action) { User.transaction(&action) }, only: :create

  def create
    # OmniAuth passes a return with neither a code nor an error on to here, without the claims.
    if auth.nil?
      failure
    elsif user = User.find_or_link_by_oidc(**claims)
      start_new_session_for user, signed_in_with: :sso
      redirect_to after_authentication_url
    else
      redirect_to new_session_path, alert: "Your SSO account has no access to Postie. Ask the owner of Postie to add you."
    end
  end

  def failure
    redirect_to new_session_path, alert: "Sign-in with SSO failed. Try again."
  end

  private
    def auth
      request.env["omniauth.auth"]
    end

    def claims
      { issuer: Rails.configuration.x.oidc.issuer, subject: auth.uid, email_address: auth.info.email, email_verified: auth.info.email_verified }
    end
end
