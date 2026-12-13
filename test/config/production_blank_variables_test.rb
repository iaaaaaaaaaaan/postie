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

  IMAGE_VALUES = { "LOG_REQUESTS" => "false", "SOLID_QUEUE_IN_PUMA" => "true" }

  %w[RAILS_LOG_LEVEL SECRET_KEY_BASE_DUMMY DATABASE_URL].each do |name|
    test "postie starts with an empty #{name} as if it were not set" do
      assert_equal settings(name => nil), settings(name => "")
    end
  end

  test "postie starts with a variable that is not valid UTF-8" do
    output, status = boot("puts :started", { "LANG" => "C.UTF-8", "POSTIE_ADMIN_PASSWORD" => "\xFF\xFE".b })

    assert status.success?, output
  end

  { "not set" => nil, "empty" => "" }.each do |state, value|
    test "the image runs postie with its LOG_REQUESTS and SOLID_QUEUE_IN_PUMA when they are #{state}" do
      assert_equal IMAGE_VALUES, entrypoint(IMAGE_VALUES.transform_values { value })
    end
  end

  test "the image runs postie with the LOG_REQUESTS and SOLID_QUEUE_IN_PUMA that an operator gives" do
    variables = { "LOG_REQUESTS" => "true", "SOLID_QUEUE_IN_PUMA" => "false" }

    assert_equal variables, entrypoint(variables)
  end

  private
    def entrypoint(variables)
      output, status = Open3.capture2e({ "PATH" => ENV["PATH"], **variables }, "bin/docker-entrypoint", "env", chdir: Rails.root.to_s, unsetenv_others: true)
      assert status.success?, output

      output.lines(chomp: true).to_h { |line| line.split("=", 2) }.slice(*IMAGE_VALUES.keys)
    end

    def settings(variables)
      output, status = boot(SCRIPT, variables)
      assert status.success?, output

      JSON.parse(output.lines.last)
    end
end
