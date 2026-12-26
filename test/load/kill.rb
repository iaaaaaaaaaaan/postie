require_relative "load_test_case"

# What is left when postie has no time to clean up, as when its container dies. A message whose request was on its way at
# that moment comes again under the same ID, but only 5 to 10 minutes later. So these tests take up to 20 minutes.
class KillTest < LoadTestCase
  test "the job process is killed while an endpoint has a request, and that message comes again and holds up no other" do
    endpoint = start_endpoint { |message| sleep 5 if message.number == 1 }
    start_postie
    url = @postie.connect(endpoint.url)

    send_webhooks url, pushes(1), per_second: 1
    assert_comes("The first message", within: 10) { endpoint.messages.any? }
    @postie.kill_worker
    others = send_webhooks(url, pushes(10, first: 2), per_second: 1)
    assert_all_arrive others, endpoint
    report "Others, from the kill on", endpoint.waits(others)

    assert_comes("The first message again", within: RECOVERED) { endpoint.messages.many? { it.number == 1 } }
    first, again = endpoint.messages.select { it.number == 1 }
    say "Came again after #{(again.at - first.at).round} s", first.delivery
    assert_only_repeats [ first ], endpoint
  end

  test "all of postie is killed under load, and each webhook that had its answer arrives once postie is back" do
    endpoint = start_endpoint { |message| sleep message.number == 100 ? 5 : 0.05 }
    start_postie
    url = @postie.connect(endpoint.url)

    sender = Thread.new { send_webhooks(url, pushes(600), per_second: 50) }
    assert_comes("Message 100", within: 20) { endpoint.messages.any? { it.number == 100 } }
    @postie.kill
    killed_at = now
    sleep 1 # The endpoint reads what was sent before.
    before = endpoint.messages.dup
    @postie.start_again
    answered = sender.value.select { it.status == 202 }

    assert_all_arrive answered, endpoint, within: RECOVERED
    assert_comes("Message 100 again", within: RECOVERED) { endpoint.messages.many? { it.number == 100 } }
    sleep 5 # One too many would come by then.
    again, first = endpoint.messages.drop(before.size).partition { endpoint.repeated.key?(it.number) }
    say "#{answered.size} of 600 webhooks had their answer", "#{before.size} messages came before the kill"
    report "The others, from the kill on", first.map { it.at - killed_at }
    report "Those that came again, from the kill on", again.map { it.at - killed_at }
    say "They came twice", *again.map(&:delivery)

    assert_only_repeats before.select { it.number == 100 || it.at > killed_at - 1 }, endpoint
  end
end
