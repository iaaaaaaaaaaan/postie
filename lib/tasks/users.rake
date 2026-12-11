namespace :users do
  desc "Create the first user from POSTIE_ADMIN_EMAIL and POSTIE_ADMIN_PASSWORD, if no user exists"
  task create_first: :environment do
    next if User.exists?

    email_address, password = ENV.values_at("POSTIE_ADMIN_EMAIL", "POSTIE_ADMIN_PASSWORD").map(&:presence)

    if email_address && password
      User.create_first(email_address:, password:)
      puts "Created the first user, #{email_address}."
    elsif email_address || password
      abort "Cannot create the first user. Set both POSTIE_ADMIN_EMAIL and POSTIE_ADMIN_PASSWORD."
    else
      puts "No user exists. Set POSTIE_ADMIN_EMAIL and POSTIE_ADMIN_PASSWORD, and start postie again to create the first user."
    end
  rescue ActiveRecord::RecordInvalid => error
    abort "Cannot create the first user. #{error.record.errors.full_messages.to_sentence}."
  end

  desc "Print a password link of the user with the email address EMAIL"
  task password_link: :environment do
    user = User.active.find_by(email_address: ENV["EMAIL"])
    abort "Cannot print a password link. Set EMAIL to the email address of an active user." unless user

    puts Rails.application.routes.url_helpers.edit_password_path(user.password_reset_token)
  end
end
