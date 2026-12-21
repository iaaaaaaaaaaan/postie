module AccountsHelper
  def sign_in_words(user)
    if user.owner?
      "This is the owner account. It signs in with its password and never with SSO, and each sign-in sends a mail to #{user.email_address}."
    elsif user.under_sso?
      "You sign in with SSO."
    elsif user.password_digest?
      "You sign in with your password."
    else
      "You have no password. To sign in again, ask for a link with “Forgot password?”."
    end
  end
end
