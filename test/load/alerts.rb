require_relative "load_test_case"
require "test_helpers/fake_mail_server"

# What people hear when messages fail, from a postie whose mail goes to a mail server of the test.
class AlertsTest < LoadTestCase
  teardown { @mail_server&.stop }

  test "1,000 messages that fail for one reason give one mail within a minute, and one more once they arrive" do
    answer = 404
    endpoint = keep(FakeEndpoint.new { [ answer, {}, [] ] })
    start_postie_with FakeMailServer.new
    url = @postie.connect(endpoint.url)

    started_at = now
    sender = Thread.new { send_webhooks(url, pushes(1_000), per_second: 50) }
    assert_comes("The mail", within: 60) { subjects.any? }
    say "The mail came after #{(now - started_at).round(1)} s"
    assert_equal [ 202 ], sender.value.map(&:status).uniq
    assert_comes("The last failure", within: 180) { @postie.ask("puts Delivery.failed.count") == "1000" }

    answer = 200
    @postie.ask("Cause.unsettled.sole.check(by: User.first)")
    assert_comes("The mail that it is over", within: 300) { subjects.many? }
    sleep 65 # One too many would come with the next run.
    assert_equal [ "#{endpoint.url} does not take what postie sends", "#{endpoint.url} delivers again" ], subjects
  end

  test "a mail comes again when postie is killed while the mail server has it" do
    endpoint = keep(FakeEndpoint.new { [ 404, {}, [] ] })
    start_postie_with FakeMailServer.new { |command| sleep 5 if command == "END OF DATA" && subjects.one? }
    send_webhooks @postie.connect(endpoint.url), pushes(1), per_second: 1

    assert_comes("The mail", within: 60) { subjects.any? }
    @postie.kill
    killed_at = now
    @postie.start_again
    assert_comes("The mail again", within: 15.minutes) { subjects.many? }
    say "Came again after #{(now - killed_at).round} s"
    assert_equal 1, subjects.uniq.size
  end

  test "beside a mail server that never answers and two slow destinations, messages arrive in 5 seconds" do
    slow, fast = Array.new(2) { start_endpoint { sleep 9 } }, start_endpoint
    failing = Array.new(3) { keep(FakeEndpoint.new { [ 404, {}, [] ] }) }
    start_postie_with FakeMailServer.new { sleep }
    slow_urls, failing_urls = [ slow, failing ].map { |all| all.map { |endpoint| @postie.connect(endpoint.url) } }
    fast_url = @postie.connect(fast.url)

    failing_urls.each { |url| send_webhooks(url, pushes(1), per_second: 1) }
    assert_comes("The first mail", within: 60) { @mail_server.clients.size.positive? }
    senders = slow_urls.map { |url| Thread.new { send_webhooks(url, pushes(12), per_second: 12) } }
    webhooks = send_webhooks(fast_url, pushes(20), per_second: 1)
    assert_all_arrive webhooks, fast
    senders.each(&:join)

    report "Beside them", fast.waits(webhooks)
    assert_operator fast.waits(webhooks).max, :<=, 5
  end

  test "beside a channel and a mail server that never answer and a slow place, messages arrive in 5 seconds" do
    slow, fast = start_endpoint { sleep 9 }, start_endpoint
    failing = Array.new(3) { keep(FakeEndpoint.new { [ 404, {}, [] ] }) }
    start_postie_with FakeMailServer.new { sleep }
    slow_url, fast_url, *failing_urls = [ slow, fast, *failing ].map { |endpoint| @postie.connect(endpoint.url) }
    channel = keep(FakeEndpoint.new { sleep 15 }) # longer than postie waits
    send_alerts_to channel.url

    failing_urls.each { |url| send_webhooks(url, pushes(1), per_second: 1) }
    assert_comes("The first alert", within: 60) { channel.requests.size.positive? }
    sender = Thread.new { send_webhooks(slow_url, pushes(12), per_second: 12) }
    webhooks = send_webhooks(fast_url, pushes(20), per_second: 1)
    assert_all_arrive webhooks, fast
    sender.join

    report "Beside them", fast.waits(webhooks)
    assert_operator fast.waits(webhooks).max, :<=, 5
    assert_predicate @mail_server.clients.size, :positive?, "The channel did not take the alert, and no mail went out"
  end

  private
    def keep(endpoint)
      @endpoints << endpoint
      endpoint
    end

    def start_postie_with(mail_server)
      @mail_server = mail_server
      start_postie(
        "SMTP_ADDRESS" => "127.0.0.1",
        "SMTP_PORT" => mail_server.port.to_s,
        "MAILER_FROM_ADDRESS" => "postie@example.com"
      )
    end

    # No page would save a URL that is not one of Slack.
    def send_alerts_to(url)
      @postie.ask <<~RUBY
        project = Project.first
        channel = Destination::Slack.new(project:, name: "ops", webhook_url: "#{url}/ops")
        channel.save!(validate: false)
        project.update!(alert_destination: channel)
        puts "Alerts go to \#{project.alert_channel.name}"
      RUBY
    end

    def subjects
      @mail_server.subjects
    end
end
