require "test_helper"
require "test_helpers/production_boot"

class ProductionRetentionTest < ActiveSupport::TestCase
  include ProductionBoot

  test "postie keeps an event for as many days as EVENT_RETENTION_DAYS says" do
    output, status = boot("puts Event::KEPT_FOR.inspect", { "EVENT_RETENTION_DAYS" => "7" })

    assert status.success?, output
    assert_equal "7 days", output.lines.last.chomp
  end

  %w[ 0 -1 30.5 30d "30" ].each do |value|
    test "postie does not start with #{value.inspect} for EVENT_RETENTION_DAYS" do
      output, status = boot("", { "EVENT_RETENTION_DAYS" => value })

      assert_not status.success?
      assert_match "EVENT_RETENTION_DAYS must be a whole number, 1 or more, not #{value.inspect}.", output
    end
  end
end
