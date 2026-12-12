require "test_helper"

class Sources::EventsControllerTest < ActionDispatch::IntegrationTest
  test "index gives the editor the recent events of a source, newest first, and its webhook URL" do
    sign_in_as users(:one)
    source = sources(:github)
    newer = source.events.create!(headers: { "X-GitHub-Event" => "issues" }, body: '{"action":"opened"}')

    get source_events_path(source)

    assert_response :success
    assert_equal hook_url(source.token), response.parsed_body["hook_url"]
    assert_equal [ newer, events(:push) ].map { JSON.parse(it.envelope.to_json) }, response.parsed_body["events"]
    assert_equal "issues", response.parsed_body["events"].first.dig("headers", "x-github-event")
  end

  test "index needs a signed-in user" do
    get source_events_path(sources(:github))

    assert_redirected_to new_session_path
  end
end
