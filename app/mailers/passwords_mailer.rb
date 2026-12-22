class PasswordsMailer < ApplicationMailer
  # A user under SSO gets no password link, neither when they ask nor when they are added.
  def reset(user)
    @user = user
    mail subject: "Set your Postie password", to: user.email_address if user && !user.under_sso?
  end
end
