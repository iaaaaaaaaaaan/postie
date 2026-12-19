require "test_helper"

class NameableTest < ActiveSupport::TestCase
  RECORDS = {
    "a source" => -> { Source.new(name: it) },
    "a watched URL" => -> { Watch.for_new_source(name: it, url: "https://example.com/feed.xml") },
    "a destination" => -> { Destination::Slack.new(name: it, webhook_url: "https://hooks.slack.com/services/T0/B0/a") }
  }

  RECORDS.each do |label, record|
    test "#{label} needs a name that fits on a page" do
      assert record.call("a" * 150).valid?
      [ nil, " ", "a" * 151 ].each { |name| assert_equal [ :name ], record.call(name).tap(&:validate).errors.attribute_names, name.inspect }
    end
  end

  test "a longer name from before stays until somebody changes it" do
    source = Source.new(name: "a" * 3_000).tap { it.save!(validate: false) }

    assert Source.find(source.id).valid?
    assert_not Source.find(source.id).update(name: "b" * 3_000)
  end
end
