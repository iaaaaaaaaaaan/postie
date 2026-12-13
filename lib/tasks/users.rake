namespace :users do
  desc "Print a password link of the user with the email address EMAIL"
  task password_link: :environment do
    user = User.active.find_by(email_address: ENV["EMAIL"])
    abort "Cannot print a password link. Set EMAIL to the email address of an active user." unless user

    puts Rails.application.routes.url_helpers.edit_password_path(user.password_reset_token)
  end
end
