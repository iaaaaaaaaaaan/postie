require "test_helper"

class LostFieldsHelperTest < ActionView::TestCase
  include VersionsHelper

  test "the words name up to four kinds of events, and count the rest" do
    {
      [ nil ] => "events",
      [ "star", nil, "push" ] => "push, star, and other events",
      %w[ a b c d ] => "a, b, c, and d events",
      %w[ a b c d e ] => "a, b, c, and 2 other kinds of events"
    }.each { |topics, kinds| assert_equal "For about 3 hours, #{kinds} have come without sender.login.", strip_tags(lost_in_words(lost(topics:))) }
  end

  test "the words count the messages for as many events as postie looks at" do
    outcomes = [ [ "delivered", 998, 7 ], [ "pending", 1, 9 ], [ "skipped", 1, 8 ] ]

    assert_equal "998+ messages went out without it and postie skipped 1+ events.", outcomes_in_words(outcomes, lost)
    assert_equal "1 message failed and postie skipped 1 event.", outcomes_in_words([ [ "failed", 1, 7 ], [ "skipped", 1, 8 ] ], lost)
    assert_nil outcomes_in_words([ [ "pending", 1, 9 ] ], lost)
  end

  private
    def lost(topics: [ "push" ]) = Wire::LostFields.new(nil, [ LostField.new(path: "body.sender.login", topics:, since: 3.hours.ago) ])
end
