require "test_helper"
require "test_helpers/production_boot"

class ProductionBlankVariablesTest < ActiveSupport::TestCase
  include ProductionBoot

  SCRIPT = <<~RUBY
    puts({
      log_level: Rails.application.config.log_level,
      secret_key_base: Rails.application.secret_key_base,
      encryption_key: Rails.application.config.active_record.encryption.primary_key,
      database: ActiveRecord::Base.configurations.configs_for(env_name: "production", name: "primary").database
    }.to_json)
  RUBY

  %w[RAILS_LOG_LEVEL SECRET_KEY_BASE_DUMMY DATABASE_URL].each do |name|
    test "postie starts with an empty #{name} as if it were not set" do
      assert_equal settings(name => nil), settings(name => "")
    end
  end

  test "postie starts with a variable that is not valid UTF-8" do
    output, status = boot("puts :started", "LANG" => "C.UTF-8", "SMTP_PASSWORD" => "\xFF\xFE".b)

    assert status.success?, output
  end

  private
    def settings(variables)
      output, status = boot(SCRIPT, variables)
      assert status.success?, output

      JSON.parse(output.lines.last)
    end
end
