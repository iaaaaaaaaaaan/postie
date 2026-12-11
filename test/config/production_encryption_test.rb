require "test_helper"
require "open3"

class ProductionEncryptionTest < ActiveSupport::TestCase
  KEYS = {
    "ACTIVE_RECORD_ENCRYPTION_PRIMARY_KEY" => "a primary key",
    "ACTIVE_RECORD_ENCRYPTION_DETERMINISTIC_KEY" => "a deterministic key",
    "ACTIVE_RECORD_ENCRYPTION_KEY_DERIVATION_SALT" => "a salt"
  }

  test "postie encrypts with the keys in the environment" do
    output, status = boot

    assert status.success?, output
    assert_equal KEYS.values, JSON.parse(output.lines.last)
  end

  KEYS.keys.product([ nil, "" ]).each do |name, value|
    test "postie does not start when #{name} is #{value.inspect}" do
      output, status = boot(name => value)

      assert_not status.success?
      assert_match name, output
    end
  end

  test "the build of the image starts without keys, and has no others" do
    output, = boot("SECRET_KEY_BASE_DUMMY" => "1", **KEYS.transform_values { nil })

    assert_match "Missing Active Record encryption credential", output
  end

  private
    def boot(variables = {})
      Open3.capture2e({ "RAILS_ENV" => "production", "SECRET_KEY_BASE" => "a secret", "SECRET_KEY_BASE_DUMMY" => nil, **KEYS, **variables }, "bin/rails", "runner", <<~RUBY, chdir: Rails.root.to_s)
        config = ActiveRecord::Encryption.config
        puts [ config.primary_key, config.deterministic_key, config.key_derivation_salt ].to_json
      RUBY
    end
end
