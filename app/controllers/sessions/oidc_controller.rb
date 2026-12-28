class Sessions::OidcController < ApplicationController
  allow_unauthenticated_access
  around_action ->(_, action) { User.transaction(&action) }, only: :create

  def create
    # OmniAuth passes a return with neither a code nor an error on to here, without the claims.
    if auth.nil?
      failure
    elsif user = User.find_or_create_by_oidc(**claims)
      start_new_session_for user, signed_in_with: :sso
      redirect_to after_authentication_url
    else
      redirect_to new_session_path, alert: refusal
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
    elsif params[:iss].present? && params[:iss] != Rails.configuration.x.oidc.issuer
      redirect_to new_session_path, alert: "That link is from an identity provider that Postie does not use."
    else
      render layout: "signed_out"
    end
  end

  private
    def refusal
      if verified? && User.exists?(owner: true, email_address: claims[:email_address])
        "The owner of Postie signs in with a password, and not with SSO."
      elsif verified? && User.scim? && !User.known_to_provider.exists?(email_address: claims[:email_address])
        "Your identity provider has not told Postie of you yet. Try again later."
      else
        "Your SSO account has no access to Postie. Ask the owner of Postie to let you in."
      end
    end

    # An address that is not can be that of somebody else, so the answer tells nothing about it.
    def verified?
      claims[:email_verified].to_s != "false"
    end

    def auth
      request.env["omniauth.auth"]
    end

    # The name claim itself: info.name makes up a name from other claims, down to the email address, when there is none.
    def claims
      { issuer: Rails.configuration.x.oidc.issuer, subject: auth.uid, email_address: auth.info.email, email_verified: auth.info.email_verified, full_name: auth.info[:name] }
    end
end
