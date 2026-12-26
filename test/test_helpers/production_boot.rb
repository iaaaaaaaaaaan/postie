require "open3"

module ProductionBoot
  CREDENTIALS = {
    secret_key_base: "a secret",
    active_record_encryption: { primary_key: "a primary key", deterministic_key: "a deterministic key", key_derivation_salt: "a salt" }
  }

  VARIABLES = { "RAILS_ENV" => "production", "BASE_URL" => "https://postie.example.com" }

  BUILD = { "SECRET_KEY_BASE_DUMMY" => "1", "BASE_URL" => nil, "RAILS_MASTER_KEY" => nil }

  private
    def boot(script, variables = {}, credentials: {})
      Dir.mktmpdir do |dir|
        key = encrypt(CREDENTIALS.deep_merge(credentials), "#{dir}/credentials.yml.enc")

        shell = ENV.select { |name, _| name.in?(%w[PATH HOME TMPDIR]) || name.start_with?("BUNDLE_", "GEM_") }
        Open3.capture2e({ **shell, **VARIABLES, "RAILS_MASTER_KEY" => key, **variables }, *rails_with_credentials_in(dir), "runner", script, chdir: Rails.root.to_s, unsetenv_others: true)
      end
    end

    # Rails reads the credentials of production from config/, where a test must leave no file, so each boot reads its own.
    def rails_with_credentials_in(dir)
      [ RbConfig.ruby, "-e", <<~RUBY ]
        require "./config/application"
        Rails.application.config.credentials.content_path = "#{dir}/credentials.yml.enc"
        Rails.application.config.credentials.key_path = "#{dir}/master.key"
        load "bin/rails"
      RUBY
    end

    def encrypt(credentials, content_path)
      key_path = "#{content_path}.key"
      File.write(key_path, ActiveSupport::EncryptedFile.generate_key)

      file = ActiveSupport::EncryptedFile.new(content_path:, key_path:, env_key: "", raise_if_missing_key: true)
      file.write(credentials.deep_stringify_keys.to_yaml)
      file.key
    end
end
