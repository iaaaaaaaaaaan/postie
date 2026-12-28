require_relative "load_test_case"

# An upgrade or a new setting stops postie while messages are on their way.
class StopTest < LoadTestCase
  test "postie stops while an endpoint has two requests, and each of six messages arrives once" do
    endpoint = start_endpoint { sleep 9 }
    start_postie
    webhooks = send_webhooks(@postie.connect(endpoint.url), pushes(6), per_second: 6)

    assert_comes("The second message", within: 10) { endpoint.messages.many? }
    stopped_at = now
    @postie.restart
    say "Back after #{(now - stopped_at).round} s"

    on_their_way = @postie.ask("puts Delivery.last(6).first(2).map(&:status).to_json")
    assert_equal %w[ delivered delivered ], JSON.parse(on_their_way)
    assert_all_arrive webhooks, endpoint
    assert_empty endpoint.repeated
  end
end
