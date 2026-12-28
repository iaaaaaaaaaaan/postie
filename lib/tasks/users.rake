namespace :users do
  desc "Print a password link of the user with the email address EMAIL"
  task password_link: :environment do
    user = User.active.find_by(email_address: ENV["EMAIL"])
    abort "Cannot print a password link. Set EMAIL to the email address of an active user." unless user
    abort "Cannot print a password link. #{user.email_address} signs in with SSO." if user.under_sso?

    puts Rails.application.routes.url_helpers.edit_password_path(user.password_reset_token)
  end

  desc "Make the user with the email address EMAIL the owner, when the owner cannot do it"
  task make_owner: :environment do
    owner = User.find_by(owner: true)
    heir = User.active.find_by(email_address: ENV["EMAIL"])
    abort "Cannot make another owner. No owner exists. Create one with bin/rails db:seed." unless owner
    abort "Cannot make another owner. Set EMAIL to the email address of an active user." unless heir
    abort "Cannot make another owner. #{heir.email_address} is the owner." unless owner.hand_over_to(heir)

    puts "#{heir.email_address} is the owner now, and signs in with a password."
    puts "Print a link to set one with bin/rails users:password_link EMAIL=#{heir.email_address}"
  end

  desc "Change the email address of the owner to EMAIL, when the owner's mailbox is lost"
  task owner_email: :environment do
    owner = User.find_by(owner: true)
    abort "Cannot change the email address of the owner. No owner exists. Create it with bin/rails db:seed." unless owner
    abort "Cannot change the email address of the owner. #{owner.errors.full_messages.to_sentence}." unless owner.update(email_address: ENV["EMAIL"].to_s)

    puts "The owner's email address is now #{owner.email_address}. Print a password link with bin/rails users:password_link EMAIL=#{owner.email_address}"
  end
end
