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

  test "index gives no webhook URL of a source that watches a URL" do
    sign_in_as users(:one)
    watch = Watch.for_new_source(name: "Deploys", url: "https://deploys.example.com").tap(&:save!)

    get source_events_path(watch.source)

    assert_nil response.parsed_body.fetch("hook_url")
  end

  test "index says how many recent events it left out, because they are too large" do
    sign_in_as users(:one)
    source = sources(:github)

    get source_events_path(source)
    assert_equal 0, response.parsed_body["left_out"]

    2.times { source.events.create!(headers: {}, body: { pad: "x" * Source::RECENT_BYTES }.to_json) }
    get source_events_path(source)

    assert_equal 2, response.parsed_body["left_out"]
    assert_equal [ events(:push).id ], response.parsed_body["events"].map { it.dig("event", "id") }
  end

  test "index has the deepest event that postie takes, and leaves out one from before that limit" do
    sign_in_as users(:one)
    deepest, deeper = [ 90, 100 ].map { |levels| "[" * levels + "1" + "]" * levels }
    event = sources(:github).receive(Webhook.new(body: deepest))
    events(:push).update_columns(body: deeper)

    get source_events_path(sources(:github))

    assert_response :success
    assert_includes response.body, deepest
    assert_equal [ [ event.id ], 1 ], [ response.parsed_body["events"].map { it.dig("event", "id") }, response.parsed_body["left_out"] ]
  end

  test "index needs a signed-in user" do
    get source_events_path(sources(:github))

    assert_redirected_to new_session_path
  end
end
