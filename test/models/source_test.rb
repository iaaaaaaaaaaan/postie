require "test_helper"

class SourceTest < ActiveSupport::TestCase
  test "a source needs a name" do
    [ nil, "", " " ].each { |name| assert Source.new(name:).invalid?, name.inspect }
    assert Source.new(name: "github").valid?
  end

  test "each source gets its own token" do
    first, second = Array.new(2) { Source.create!(name: "github") }

    assert_operator first.token.size, :>=, 24
    assert_not_equal first.token, second.token
  end

  test "the database has no readable token, and still finds a source by its token" do
    source = Source.create!(name: "github")
    stored = Source.connection.select_value("SELECT token FROM sources WHERE id = #{source.id}")

    assert_no_match source.token, stored
    assert_equal source, Source.find_by(token: source.token)
  end

  test "recent events are the newest ones, as many as fit in the budget as the editor gets them" do
    source = sources(:github)
    events = Array.new(3) { |i| source.events.create!(headers: {}, body: { n: i, pad: "x" * 100 }.to_json) }
    size = events.last.envelope.to_json.bytesize

    assert_equal [ events[2], events[1], events[0], events(:push) ], source.recent_events.to_a
    stub_const(Source, :RECENT_EVENTS, 2) { assert_equal events.last(2).reverse, source.recent_events.to_a }
    stub_const(Source, :RECENT_BYTES, size * 2) { assert_equal events.last(2).reverse, source.recent_events.to_a }
    stub_const(Source, :RECENT_BYTES, size - 1) { assert_empty source.recent_events }
  end

  test "the budget of recent events counts < > & as the six bytes each that the editor gets" do
    source = sources(:github)
    events = Array.new(3) { source.events.create!(headers: {}, body: JSON.generate(text: "<&>" * 100)) }

    stub_const(Source, :RECENT_BYTES, events.last.envelope.to_json.bytesize * 2) { assert_equal events.last(2).reverse, source.recent_events.to_a }
  end
end
