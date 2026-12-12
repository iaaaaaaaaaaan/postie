require "test_helper"
require "test_helpers/slack_test_helper"

class Destination::SlackTemplateTest < ActiveSupport::TestCase
  include SlackTestHelper

  PUSH = { repository: { full_name: "addmargins/postie" }, commits: [ { message: "Fix" }, { message: "Test" } ] }

  {
    "values" => [ "{{ payload.repository.full_name }} by {{ headers[\"x-github-event\"] }} from {{ source.name }}", "addmargins/postie by push from github" ],
    "a loop" => [ "{% for commit in payload.commits %}- {{ commit.message }}\n{% endfor %}", "- Fix\n- Test\n" ],
    "a condition that holds" => [ "{% if headers[\"x-github-event\"] == \"push\" %}Pushed{% endif %}", "Pushed" ],
    "Slack's own syntax" => [ "<!here> & <https://example.com|View>", "<!here> & <https://example.com|View>" ],
    "a value that is missing" => [ "a{{ payload.missing.value }}b", "ab" ]
  }.each do |content, (template, text)|
    test "a message with #{content}" do
      assert_equal text, message_for(template, body: PUSH.to_json, headers: { "x-github-event" => "push" })
    end
  end

  test "a payload that is not an object" do
    assert_equal "1,2", message_for("{{ payload | join: \",\" }}", body: "[1,2]")
    assert_equal "a", message_for("{{ payload }}", body: '"a"')
  end

  test "a value cannot notify a channel or fake a link" do
    body = { text: "<!channel> & <https://example.com|View>", list: [ { a: "<!here>" } ] }.to_json

    assert_equal "&lt;!channel&gt; &amp; &lt;https://example.com|View&gt; &lt;!here&gt;", message_for("{{ payload.text }} {{ payload.list[0].a }}", body:)
  end

  test "a key cannot notify a channel" do
    assert_equal "&lt;!channel&gt;", message_for("{% for pair in payload %}{{ pair[0] }}{% endfor %}", body: '{"<!channel>":1}')
    assert_equal '{"a"=>{"&lt;!channel&gt;"=>["&lt;!here&gt;"]}}', message_for("{{ payload }}", body: '{"a":{"<!channel>":["<!here>"]}}')
  end

  test "a header and the name of a source cannot notify a channel" do
    sources(:github).update!(name: "<!here>")

    assert_equal "&lt;!channel&gt; &lt;!here&gt;", message_for("{{ headers[\"x-a\"] }} {{ source.name }}", headers: { "x-a" => "<!channel>" })
  end

  {
    "url_decode" => "%3C!channel%3E",
    "base64_decode" => "PCFjaGFubmVsPg==",
    "base64_url_safe_decode" => "PCFjaGFubmVsPg=="
  }.each do |filter, text|
    test "#{filter} cannot bring back what postie escapes" do
      assert_nil message_for("{{ payload | #{filter} }}", body: text.to_json)
      assert_equal "Liquid error (line 1): undefined filter #{filter}", Delivery.sole.last_error
    end
  end

  {
    "too many steps" => "{% for a in payload %}{% for b in payload %}{% if a != b %}x{% endif %}{% endfor %}{% endfor %}",
    "too many bytes" => "{% for a in payload %}{{ payload }}{% endfor %}"
  }.each do |problem, template|
    test "a message that takes #{problem} fails" do
      assert_nil message_for(template, body: Array.new(1000) { "a" * 10 }.to_json)
      assert_equal "Liquid error: Memory limits exceeded", Delivery.sole.last_error
    end
  end

  private
    def message_for(template, body: "{}", headers: {})
      slack = start_slack
      connection = connect(sources(:github), "#{slack.url}/services/deploys", template:)
      event = events(:push).tap { it.update!(body:, headers:) }

      Delivery.delete_all
      Delivery.create!(event:, connection:).deliver

      texts_sent_to(slack).first
    end
end
