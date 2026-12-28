require "open3"

module ProductionBoot
  REQUIRED = {
    "BASE_URL" => "https://postie.example.com",
    "SECRET_KEY_BASE" => "a secret",
    "ACTIVE_RECORD_ENCRYPTION_PRIMARY_KEY" => "a primary key",
    "ACTIVE_RECORD_ENCRYPTION_DETERMINISTIC_KEY" => "a deterministic key",
    "ACTIVE_RECORD_ENCRYPTION_KEY_DERIVATION_SALT" => "a salt"
  }

  private
    # Runs the script in a production that has these variables and none of the shell's own.
    def boot(script, variables = {})
      shell = ENV.select { |name, _| name.in?(%w[ PATH HOME TMPDIR ]) || name.start_with?("BUNDLE_", "GEM_") }
      environment = { **shell, "RAILS_ENV" => "production", **variables }

      Open3.capture2e(environment, "bin/rails", "runner", script, chdir: Rails.root.to_s, unsetenv_others: true)
    end
end
