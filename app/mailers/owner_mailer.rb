# The owner signs in with a password alone, also while SSO is on, so each sign-in is told to its mailbox.
class OwnerMailer < ApplicationMailer
  def signed_in(owner, at, ip_address, user_agent)
    @at, @ip_address, @user_agent = at, ip_address, user_agent
    mail subject: "Someone signed in to Postie as the owner", to: owner.email_address
  end
end
