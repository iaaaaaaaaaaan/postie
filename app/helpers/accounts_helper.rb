module AccountsHelper
  def sign_in_words(user)
    if user.owner? && !user.password_digest?
      "The owner signs in with a password and never with SSO. " \
        "You have none yet. To set one, ask for a link with “Forgot password?” on the sign-in page."
    elsif user.owner? && ActionMailer::Base.perform_deliveries
      "The owner signs in with a password and never with SSO. Each sign-in sends a mail to this address."
    elsif user.owner?
      "The owner signs in with a password and never with SSO."
    else
      case user.sign_in_way
      when :sso then "You sign in with SSO."
      when :password then "You sign in with your password."
      when :password_link then "You have no password. To sign in again, ask for a link with “Forgot password?”."
      else "The SSO issuer that linked you is not the one postie uses now, so you cannot sign in again."
      end
    end
  end
end
