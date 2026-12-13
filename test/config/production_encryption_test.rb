require "test_helper"
require "test_helpers/production_boot"

class ProductionEncryptionTest < ActiveSupport::TestCase
  include ProductionBoot

  SCRIPT = <<~RUBY
    config = ActiveRecord::Encryption.config
    puts [ config.primary_key, config.deterministic_key, config.key_derivation_salt ].to_json
  RUBY

  test "postie encrypts with the keys in its credentials" do
    output, status = boot(SCRIPT)

    assert status.success?, output
    assert_equal CREDENTIALS[:active_record_encryption].values, JSON.parse(output.lines.last)
  end

  test "the build of the image starts without keys, and has no others" do
    output, = boot(SCRIPT, BUILD)

    assert_match "Missing Active Record encryption credential", output
  end
end
