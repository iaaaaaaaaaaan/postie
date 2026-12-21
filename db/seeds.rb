# This file should ensure the existence of records required to run the application in every environment (production,
# development, test). The code here should be idempotent so that it can be executed at any point in every environment.
# The data can then be loaded with the bin/rails db:seed command (or created alongside the database with db:setup).
#
# Example:
#
#   ["Action", "Comedy", "Drama", "Horror"].each do |genre_name|
#     MovieGenre.find_or_create_by!(name: genre_name)
#   end

unless User.exists?
  email_address, password = ENV.values_at("POSTIE_OWNER_EMAIL", "POSTIE_OWNER_PASSWORD").map(&:presence)

  if email_address && password
    begin
      User.create_first(email_address:, password:)
    rescue ActiveRecord::RecordInvalid => error
      abort "Cannot create the first user. #{error.record.errors.full_messages.to_sentence}."
    end
    puts "Created the first user, #{email_address}."
  elsif email_address || password
    abort "Cannot create the first user. Set both POSTIE_OWNER_EMAIL and POSTIE_OWNER_PASSWORD."
  else
    puts "No user exists. Set POSTIE_OWNER_EMAIL and POSTIE_OWNER_PASSWORD, and run bin/rails db:seed to create the first user."
  end
end
