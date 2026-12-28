# This file should ensure the existence of records required to run the application in every environment (production,
# development, test). The code here should be idempotent so that it can be executed at any point in every environment.
# The data can then be loaded with the bin/rails db:seed command (or created alongside the database with db:setup).
#
# Example:
#
#   ["Action", "Comedy", "Drama", "Horror"].each do |genre_name|
#     MovieGenre.find_or_create_by!(name: genre_name)
#   end

# The container runs this file at each start, so postie does not start with other keys than before.
begin
  Source.first&.token
  Source.where.not(signing_secret: nil).first&.signing_secret
  Destination.first&.config
rescue ActiveRecord::Encryption::Errors::Decryption
  abort "postie cannot read the secrets in its database. The ACTIVE_RECORD_ENCRYPTION_* keys are not those of this database."
end

# The owner is an account, not a person, that a group mailbox can hold. It comes when none exists, also after SCIM made
# users. The address of a user is taken, so a person never becomes the owner.
unless User.exists?(owner: true)
  missing = %w[ POSTIE_OWNER_EMAIL POSTIE_OWNER_PASSWORD ].select { |name| ENV[name].blank? }
  abort "postie does not start without an owner. Set #{missing.to_sentence}." if missing.any?

  begin
    User.transaction do
      owner = User.create!(email_address: ENV["POSTIE_OWNER_EMAIL"], password: ENV["POSTIE_OWNER_PASSWORD"], owner: true)
      Project.first_or_create!(name: "Main").memberships.create!(user: owner, admin: true)
    end
  rescue ActiveRecord::RecordInvalid => error
    abort "Cannot create the owner. #{error.record.errors.full_messages.to_sentence}."
  end
  puts "Created the owner, #{ENV["POSTIE_OWNER_EMAIL"]}."
end
