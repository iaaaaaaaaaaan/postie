require "test_helper"
require "test_helpers/delivery_test_helper"

class Wire::StripTest < ActiveSupport::TestCase
  include DeliveryTestHelper

  setup do
    freeze_time
    @github = sources(:github)
  end

  test "a strip has the last hour in twelve bars of five minutes" do
    eng = connect(@github)
    { 1.minute => :delivered, 4.minutes => :failed, 6.minutes => :retrying, 7.minutes => :queued, 58.minutes => :skipped, 61.minutes => :delivered }
      .each { |ago, outcome| receive_event(@github, { eng => outcome }, at: ago.ago) }

    strip = strips.sole

    assert_equal 12, strip.bars.size
    assert_equal [ [ 0, [ 0, 0, 1 ] ], [ 10, [ 0, 1, 1 ] ], [ 11, [ 1, 1, 0 ] ] ],
      strip.bars.each_with_index.filter_map { |bar, index| [ index, bar.deconstruct_keys(nil).values ] if bar.total.positive? }
    assert_equal 5, strip.total
  end

  test "the connections that need a person come first" do
    quiet, healthy, retrying, failing = %w[ a b c d ].map { connect(@github, it) }
    receive_event(@github, { healthy => :delivered, retrying => :retrying, failing => :failed })

    assert_equal [ [ failing, :failing ], [ retrying, :retrying ], [ healthy, :healthy ], [ quiet, :quiet ] ], strips.map { [ it.connection, it.health ] }
  end

  private
    def strips
      Wire::Strip.all(Wire::Trouble.all)
    end
end
