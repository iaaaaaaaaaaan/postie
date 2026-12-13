require "open3"

module ProductionBoot
  CREDENTIALS = {
    secret_key_base: "a secret",
    active_record_encryption: { primary_key: "a primary key", deterministic_key: "a deterministic key", key_derivation_salt: "a salt" }
  }

  VARIABLES = { "RAILS_ENV" => "production", "BASE_URL" => "https://postie.example.com" }

  BUILD = { "SECRET_KEY_BASE_DUMMY" => "1", "BASE_URL" => nil, "RAILS_MASTER_KEY" => nil }

  private
    # Rails reads the credentials of production from config/, where a test must leave no file, so each boot reads its own.
    def boot(script, variables = {}, credentials: {})
      Dir.mktmpdir do |dir|
        content_path, key_path = "#{dir}/credentials.yml.enc", "#{dir}/master.key"
        key = encrypt(CREDENTIALS.deep_merge(credentials), content_path)

        rails = <<~RUBY
          require "./config/application"
          Rails.application.config.credentials.content_path = #{content_path.dump}
          Rails.application.config.credentials.key_path = #{key_path.dump}
          load "bin/rails"
        RUBY

        shell = ENV.select { |name, _| name.in?(%w[PATH HOME TMPDIR]) || name.start_with?("BUNDLE_", "GEM_") }
        Open3.capture2e({ **shell, **VARIABLES, "RAILS_MASTER_KEY" => key, **variables }, RbConfig.ruby, "-e", rails, "runner", script, chdir: Rails.root.to_s, unsetenv_others: true)
      end
    end

    def encrypt(credentials, content_path)
      key_path = "#{content_path}.key"
      File.write(key_path, ActiveSupport::EncryptedFile.generate_key)

      file = ActiveSupport::EncryptedFile.new(content_path:, key_path:, env_key: "", raise_if_missing_key: true)
      file.write(credentials.deep_stringify_keys.to_yaml)
      file.key
    end
end
