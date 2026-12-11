class PasswordsMailer < ApplicationMailer
  def reset(user)
    @user = user
    mail subject: "Set your Postie password", to: user.email_address if user
  end
end
