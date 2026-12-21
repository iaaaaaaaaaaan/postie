# The owner is a shared account, so each sign-in to it goes to its mailbox, where everyone who holds the account sees it.
class OwnerMailer < ApplicationMailer
  def signed_in(owner, at, ip_address, user_agent)
    @at, @ip_address, @user_agent = at, ip_address, user_agent
    mail subject: "Someone signed in to Postie as the owner", to: owner.email_address
  end
end
