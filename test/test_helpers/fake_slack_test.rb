require "test_helper"
require "test_helpers/fake_slack"

# The stand-in of verify-postie, for Slack and for an HTTP endpoint.
class FakeSlackTest < ActiveSupport::TestCase
  test "takes JSON, and any other text as it is" do
    log = StringIO.new
    slack = FakeSlack.new(log:)

    { '{"text":"Hello"}' => "application/json; charset=utf-8", "Deploy 2.10 is done" => "text/plain" }.each do |body, type|
      assert_equal "200", Net::HTTP.post(URI(slack.url), body, "content-type" => type).code
    end
    assert_equal [ { "text" => "Hello" }, "Deploy 2.10 is done" ], log.string.lines.map { JSON.parse(it)["message"] }
  ensure
    slack&.stop
  end
end
