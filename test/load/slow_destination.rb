require_relative "load_test_case"

# A slow destination takes 9 seconds for each answer, and postie waits for 10. postie misses this promise today: the slow
# requests take every thread of the job process, and all other messages wait for them.
class SlowDestinationTest < LoadTestCase
  { "one slow destination" => 1, "two slow destinations" => 2 }.each do |name, count|
    test "beside #{name}, the messages to another arrive in 5 seconds" do
      slow, fast = Array.new(count) { start_endpoint { sleep 9 } }, start_endpoint
      start_postie
      slow_urls, fast_url = slow.map { @postie.connect(it.url) }, @postie.connect(fast.url)

      senders = slow_urls.map { |url| Thread.new { send_webhooks(url, pushes(12), per_second: 12) } }
      webhooks = send_webhooks(fast_url, pushes(20), per_second: 1)
      assert_all_arrive webhooks, fast
      slow.zip(senders) { |endpoint, sender| assert_all_arrive sender.value, endpoint }

      report "Beside #{name}", fast.waits(webhooks)
      slow.zip(senders) { |endpoint, sender| report "To a slow one", endpoint.waits(sender.value) }
      assert_operator fast.waits(webhooks).max, :<=, 5
    end
  end
end
