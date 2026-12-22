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

  # The identity provider's dashboard links here. A signed-in user stays signed in, so a link from another site cannot
  # swap the session.
  def initiate
    if authenticated?
      redirect_to root_path
    elsif params[:iss].present? && origin(params[:iss]) != origin(Rails.configuration.x.oidc.issuer)
      redirect_to new_session_path, alert: "That link is from an identity provider that Postie does not use."
    else
      render layout: "signed_out"
    end
  end

  private
    # An identity provider can send its own address as iss, which differs in its path from the issuer that postie uses.
    def origin(url)
      uri = URI.parse(url.to_s)
      uri.origin if uri.is_a?(URI::HTTP)
    rescue URI::InvalidURIError
    end

    def auth
      request.env["omniauth.auth"]
    end

    # The name claim itself: info.name makes up a name from other claims, down to the email address, when there is none.
    def claims
      { issuer: Rails.configuration.x.oidc.issuer, subject: auth.uid, email_address: auth.info.email, email_verified: auth.info.email_verified, full_name: auth.info[:name] }
    end
end
