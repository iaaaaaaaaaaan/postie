require "test_helper"

class Sources::EventsControllerTest < ActionDispatch::IntegrationTest
  setup { sign_in_as users(:one) }

  test "index gives the editor the recent events of a source by their kind, one that it asks for, and the webhook URL" do
    source = sources(:github)
    asked, _, _ = Array.new(3) { source.receive(Webhook.new(headers: { "x-github-event" => "issues" }, body: '{"action":"opened"}')) }
    newest = source.receive(Webhook.new(headers: { "x-github-event" => "issues" }, body: '{"action":"opened"}'))

    stub_const(Source::Examples, :RECENT, 1) { get source_events_path(source), params: { event_id: asked.id } }

    assert_response :success
    assert_equal hook_url(source.token), response.parsed_body["hook_url"]
    assert_equal [ [ "issues · opened", [ newest, asked ], newest.id, false ], [ nil, [ events(:push) ], nil, false ] ].map { |topic, events, older, missed|
      { topic:, events: events.map(&:envelope), older:, missed: }
    }.then { JSON.parse(it.to_json) }, response.parsed_body["groups"]
  end

  test "index gives the older events of the same kind as another, ten at most" do
    source = sources(:github)
    oldest, *others = Array.new(12) { source.receive(Webhook.new(headers: { "x-github-event" => "star" }, body: "{}")) }

    get source_events_path(source), params: { before: others.last.id, count: 2 }
    assert_equal [ others[-3..-2].reverse.map(&:id), others[-3].id ], [ ids, response.parsed_body["older"] ]
    get source_events_path(source), params: { before: others.last.id, count: 1_000 }
    assert_equal [ others[..-2].reverse.map(&:id), others.first.id ], [ ids, response.parsed_body["older"] ]
    get source_events_path(source), params: { before: others.first.id, count: 10 }
    assert_equal [ [ oldest.id ], nil ], [ ids, response.parsed_body["older"] ]
    get source_events_path(sources(:shop)), params: { before: others.last.id }
    assert_response :not_found
  end

  test "index says that a source has no events, in words that are true after 90 days too" do
    get source_events_path(sources(:shop))
    assert_equal "No events yet", response.parsed_body["none"]

    sources(:shop).update!(created_at: 91.days.ago)
    get source_events_path(sources(:shop))
    assert_equal "No events in the last 90 days", response.parsed_body["none"]
  end

  test "index gives no webhook URL of a source that watches a URL" do
    watch = Watch.for_new_source(name: "Deploys", url: "https://deploys.example.com").tap(&:save!)

    get source_events_path(watch.source)

    assert_nil response.parsed_body.fetch("hook_url")
  end

  test "index has the deepest event that postie takes, and leaves out one from before that limit" do
    deepest, deeper = [ 90, 100 ].map { |levels| "[" * levels + "1" + "]" * levels }
    event = sources(:github).receive(Webhook.new(body: deepest))
    events(:push).update_columns(body: deeper)

    get source_events_path(sources(:github))

    assert_response :success
    assert_includes response.body, deepest
    assert_equal [ event.id ], response.parsed_body["groups"].sole["events"].map { it.dig("event", "id") }
  end

  private
    def ids = response.parsed_body["events"].map { it.dig("event", "id") }
end
