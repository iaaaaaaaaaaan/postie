require "test_helper"

class ConnectionTest < ActiveSupport::TestCase
  test "two connections can join the same source and destination" do
    2.times { create_connection }

    assert_equal 2, sources(:github).connections.count
  end

  {
    "no text" => [ " \n", "Template can't be blank" ],
    "an unclosed tag" => [ "a\n{% if payload %}", "Template is invalid. Liquid syntax error (line 2): 'if' tag was never closed" ],
    "a pipe too many" => [ "{{ a | | b }}", "Template is invalid. Liquid syntax error (line 1): Expected id but found pipe in \"{{ a | | b }}\"" ],
    "an unknown tag" => [ "{% assert a %}", "Template is invalid. Liquid syntax error (line 1): Unknown tag 'assert'" ],
    "too many levels" => [ "{{ a#{"[a" * 10_000}#{"]" * 10_000} }}", "Template is invalid. stack level too deep" ]
  }.each do |problem, (template, message)|
    test "a template with #{problem} is refused" do
      connection = Connection.new(source: sources(:github), destination: destinations(:deploys), template:)

      assert connection.invalid?
      assert_equal [ message ], connection.errors.full_messages
    end
  end

  %i[ source destination ].each do |owner|
    test "deleting a #{owner} deletes its connections, and no others" do
      create_connection
      other = create_connection(source: sources(:stripe), destination: Destination::Slack.create!(name: "alerts", webhook_url: "http://127.0.0.1:9/alerts"))

      { source: sources(:github), destination: destinations(:deploys) }.fetch(owner).destroy!

      assert_equal [ other ], Connection.all
    end
  end

  private
    def create_connection(source: sources(:github), destination: destinations(:deploys))
      Connection.create!(source:, destination:, template: "Hello")
    end
end
