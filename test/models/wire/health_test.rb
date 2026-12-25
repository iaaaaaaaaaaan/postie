require "test_helper"
require "test_helpers/delivery_test_helper"

class Wire::HealthTest < ActiveSupport::TestCase
  include DeliveryTestHelper

  setup do
    freeze_time
    @github = sources(:github)
  end

  test "a connection has its last hour in twelve bars of five minutes, with what was sent and what was not" do
    eng = connect(@github)
    { 1.minute => :delivered, 4.minutes => :failed, 6.minutes => :retrying, 7.minutes => :queued, 58.minutes => :skipped, 61.minutes => :delivered }
      .each { |ago, outcome| receive_event(@github, { eng => outcome }, at: ago.ago) }

    health = healths.sole

    assert_equal 12, health.bars.size
    assert_equal [ [ 0, [ 0, 1 ] ], [ 10, [ 0, 2 ] ], [ 11, [ 1, 1 ] ] ],
      health.bars.each_with_index.filter_map { |bar, index| [ index, bar.deconstruct_keys(nil).values ] if bar.total.positive? }
    assert_equal 5, health.total
  end

  test "the connections that need a person come first, then those that hold what came" do
    names = %i[ quiet healthy one_on_its_way gathering in_line catching_up throttled paused retrying down failing ]
    all = names.index_with { connect(@github, it.to_s) }
    all => { quiet:, healthy:, one_on_its_way:, gathering:, in_line:, catching_up:, throttled:, paused:, retrying:, down:, failing: }
    receive_event(@github, { healthy => :delivered, one_on_its_way => :queued, gathering => :queued, paused => :retrying, retrying => :retrying, down => :queued, failing => :failed })
    2.times { receive_event(@github, { in_line => :queued }) }
    [ one_on_its_way, in_line ].each { it.destination.update_columns(next_turn_at: Time.current) }
    gathering.update!(bundle_over: 3)
    gathering.deliveries.update_all(bundle_at: 1.minute.from_now)
    { catching_up:, throttled:, down: }.each { |health, connection| connection.destination.update_columns(health:, next_turn_at: 1.minute.from_now) }
    [ paused, failing ].each(&:pause)

    assert_equal [
      [ failing, :failing, :paused ], [ down, :down, :down ], [ retrying, :retrying, nil ], [ paused, :paused, :paused ], [ throttled, :throttled, :throttled ],
      [ catching_up, :catching_up, :catching_up ], [ gathering, :in_line, :in_line ], [ in_line, :in_line, :in_line ], [ healthy, :healthy, nil ], [ one_on_its_way, :healthy, nil ], [ quiet, :quiet, nil ]
    ], healths.map { [ it.connection, it.state, it.hold ] }
  end

  test "what a paused connection holds is not tried again" do
    eng = connect(@github)
    receive_event(@github, { eng => :retrying })
    assert_equal :retrying, healths.sole.state

    eng.pause
    assert_equal :paused, healths.sole.state
    assert_empty Wire::Trouble.all
    assert_empty Delivery.in_trouble
  end

  private
    def healths
      Wire::Health.all(Wire::Trouble.all)
    end
end
