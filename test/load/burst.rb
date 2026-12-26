require_relative "load_test_case"

# Many webhooks at the same time, for one destination without a rate that answers in 50 ms.
class BurstTest < LoadTestCase
  setup do
    @endpoint = start_endpoint { sleep 0.05 }
    start_postie
    @url = @postie.connect(@endpoint.url)
  end

  [ 20, 50, 100 ].each do |per_second|
    test "#{per_second} webhooks a second for 10 seconds have an answer in 2 seconds, and their messages go out in a minute" do
      webhooks = send_webhooks(@url, pushes(per_second * 10), per_second:)
      assert_each_arrives_once webhooks

      report "#{per_second} a second, answers", webhooks.map(&:wait)
      report "#{per_second} a second, messages", @endpoint.waits(webhooks)
      assert_operator webhooks.map(&:wait).max, :<=, 2
      assert_operator @endpoint.waits(webhooks).max, :<=, 60
    end
  end

  test "four webhooks of 25 MiB among 50 a second have an answer in 10 seconds" do
    small, large = pushes(500), pushes(4, first: 501, bytes: Webhook::MAX_BODY_SIZE)
    sender = Thread.new { send_webhooks(@url, large, per_second: 0.4) }
    small, large = send_webhooks(@url, small, per_second: 50), sender.value
    assert_each_arrives_once small + large

    report "25 MiB among 50 a second, answers", large.map(&:wait)
    report "25 MiB among 50 a second, messages", @endpoint.waits(large)
    report "50 a second beside them, answers", small.map(&:wait)
    report "50 a second beside them, messages", @endpoint.waits(small)
    assert_operator large.map(&:wait).max, :<=, 10
    assert_operator @endpoint.waits(small + large).max, :<=, 60
  end

  private
    def assert_each_arrives_once(webhooks)
      assert_equal({ 202 => webhooks.size }, webhooks.map(&:status).tally, "What postie answered")
      assert_all_arrive webhooks, @endpoint
      sleep 5 # One too many would come by then.
      assert_empty @endpoint.repeated, "Came more than once"
    end
end
