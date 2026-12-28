# This file should ensure the existence of records required to run the application in every environment (production,
# development, test). The code here should be idempotent so that it can be executed at any point in every environment.
# The data can then be loaded with the bin/rails db:seed command (or created alongside the database with db:setup).
#
# Example:
#
#   ["Action", "Comedy", "Drama", "Horror"].each do |genre_name|
#     MovieGenre.find_or_create_by!(name: genre_name)
#   end

project = Project.first_or_create!(name: "Main")

unless User.exists?(owner: true)
  email_address, password = ENV.values_at("POSTIE_OWNER_EMAIL", "POSTIE_OWNER_PASSWORD").map(&:presence)

  if email_address && password
    begin
      User.create_owner(email_address:, password:)
    rescue ActiveRecord::RecordInvalid => error
      abort "Cannot create the owner. #{error.record.errors.full_messages.to_sentence}."
    end
    puts "Created the owner, #{email_address}."
  elsif email_address || password
    abort "Cannot create the owner. Set both POSTIE_OWNER_EMAIL and POSTIE_OWNER_PASSWORD."
  else
    puts "No owner exists. Set POSTIE_OWNER_EMAIL and POSTIE_OWNER_PASSWORD, and run bin/rails db:seed to create the owner."
  end
end

if (owner = User.find_by(owner: true))
  project.memberships.find_or_create_by!(user: owner) { |membership| membership.admin = true }
end
