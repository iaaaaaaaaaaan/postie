require "open3"

module ProductionBoot
  KEYS = {
    "ACTIVE_RECORD_ENCRYPTION_PRIMARY_KEY" => "a primary key",
    "ACTIVE_RECORD_ENCRYPTION_DETERMINISTIC_KEY" => "a deterministic key",
    "ACTIVE_RECORD_ENCRYPTION_KEY_DERIVATION_SALT" => "a salt"
  }

  VARIABLES = {
    "RAILS_ENV" => "production",
    "SECRET_KEY_BASE" => "a secret",
    "SECRET_KEY_BASE_DUMMY" => nil,
    "BASE_URL" => "https://postie.example.com",
    "SMTP_ADDRESS" => nil,
    **KEYS
  }

  BUILD = { "SECRET_KEY_BASE_DUMMY" => "1", "BASE_URL" => nil, **KEYS.transform_values { nil } }

  private
    def boot(script, variables = {})
      Open3.capture2e({ **VARIABLES, **variables }, "bin/rails", "runner", script, chdir: Rails.root.to_s)
    end
end
