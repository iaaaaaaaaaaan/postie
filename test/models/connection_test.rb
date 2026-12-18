require "test_helper"

class ConnectionTest < ActiveSupport::TestCase
  test "two connections can join the same source and destination" do
    2.times { create_connection }

    assert_equal 2, sources(:github).connections.count
  end

  test "the flow comes as JSON from the editor" do
    connection = Connection.new(source: sources(:github), destination: destinations(:deploys), transform: sending("Hello").to_json)

    assert connection.valid?
    assert_equal sending("Hello"), connection.transform
  end

  {
    "nothing" => [ nil, 'Transform is invalid. A transform is { "mode": "visual", "steps": [...] } or { "mode": "javascript", "code": "..." }.' ],
    "text that is not JSON" => [ "{", 'Transform is invalid. A transform is { "mode": "visual", "steps": [...] } or { "mode": "javascript", "code": "..." }.' ],
    "a step after Send" => [ { "mode" => "visual", "steps" => sending("a")["steps"] * 2 }, "Transform is invalid. A Send ends the run, so no step can follow it." ],
    "a format postie does not know" => [ sending("a").tap { it["steps"][0]["fields"]["text"] = [ { "t" => "value", "value" => { "path" => "body", "fns" => [ { "fn" => "eval" } ] } } ] }, 'Transform is invalid. "eval" is not a format for Slack.' ]
  }.each do |problem, (transform, message)|
    test "a flow with #{problem} is refused" do
      connection = Connection.new(source: sources(:github), destination: destinations(:deploys), transform:)

      assert connection.invalid?
      assert_equal [ message ], connection.errors.full_messages
    end
  end

  %i[ source destination ].each do |owner|
    test "deleting a #{owner} deletes its connections, and no others" do
      create_connection
      other = create_connection(source: sources(:shop), destination: Destination::Slack.create!(name: "alerts", webhook_url: "http://127.0.0.1:9/alerts"))

      { source: sources(:github), destination: destinations(:deploys) }.fetch(owner).destroy!

      assert_equal [ other ], Connection.all
    end
  end

  private
    def create_connection(source: sources(:github), destination: destinations(:deploys))
      Connection.create!(source:, destination:, transform: sending("Hello"))
    end
end
