module AccountsHelper
  def sign_in_words(user)
    if user.owner?
      "This is the owner account. It signs in with its password and never with SSO, and each sign-in sends a mail to #{user.email_address}."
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
