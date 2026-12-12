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
    "BASE_URL" => "https://postie.example.com",
    **KEYS
  }

  BUILD = { "SECRET_KEY_BASE_DUMMY" => "1", "BASE_URL" => nil, **KEYS.transform_values { nil } }

  private
    def boot(script, variables = {})
      shell = ENV.select { |name, _| name.in?(%w[PATH HOME TMPDIR]) || name.start_with?("BUNDLE_", "GEM_") }
      Open3.capture2e({ **shell, **VARIABLES, **variables }, "bin/rails", "runner", script, chdir: Rails.root.to_s, unsetenv_others: true)
    end
end
