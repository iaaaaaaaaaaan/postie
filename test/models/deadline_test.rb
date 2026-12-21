require "test_helper"
require "test_helpers/raw_server"

# Each of these answers sends something all the time, or leaves postie waiting where no other limit counts. So without the
# deadline each of them holds postie for much longer, and most without end. A mail has no deadline but in Send test, since a
# mail server can take a mail after postie has left.
class DeadlineTest < ActiveJob::TestCase
  OK = "HTTP/1.1 200 OK\r\n"
  A_MAIL = { "mode" => "javascript", "code" => "return { subject: 'a', text: 'b' }" }

  setup { stub_limit 1 }

  teardown do
    stub_limit @limit
    @server&.stop
    @mailer&.delivery_method = :test
  end

  {
    "a status line that never ends" => [ "HTTP/1.1 200 ", "O" ],
    "headers that never end" => [ OK, "x-a: 1\r\n" ],
    "answers before the answer" => [ "", "HTTP/1.1 102 Processing\r\n\r\n" ],
    "the size of a chunk that never ends" => [ "#{OK}transfer-encoding: chunked\r\n\r\n1;", "a" ],
    "headers after the last chunk" => [ "#{OK}transfer-encoding: chunked\r\n\r\n0\r\n", "x-a: 1\r\n" ],
    "half a chunk" => [ "#{OK}transfer-encoding: chunked\r\n\r\nff\r\nhalf", "" ]
  }.each do |answer, (start, piece)|
    test "a delivery to an endpoint that sends #{answer} ends in time, and goes out again later" do
      delivery = delivery_to { |client| client.readpartial(10_000) && client.write(start) && RawServer.drip(client, piece) }

      in_time { DeliveryJob.perform_now(delivery.id) }

      assert_tried_again delivery, "The endpoint did not answer in time."
    end
  end

  test "a delivery to an endpoint that takes the request a little at a time ends in time" do
    delivery = delivery_to(text: "a" * 3.megabytes) { |client| loop { client.readpartial(10_000) && sleep(0.05) } }

    in_time { DeliveryJob.perform_now(delivery.id) }

    assert_tried_again delivery, "The endpoint did not answer in time."
  end

  test "a delivery to an endpoint that never agrees on a secure connection ends in time" do
    delivery = delivery_to(scheme: "https") { sleep }

    in_time { DeliveryJob.perform_now(delivery.id) }

    assert_tried_again delivery, "The endpoint did not answer in time."
  end

  test "a mail to a server that stops answering ends at the read timeout, and goes out again later" do
    destination = Destination::Mail.create!(name: "team", address: "team@example.com")
    use_mail_server DestinationMailer, { "." => "" }, read_timeout: 1
    delivery = delivery_of(destination, A_MAIL)

    in_time { DeliveryJob.perform_now(delivery.id) }

    assert_tried_again delivery, "The mail server did not answer in time."
  end

  test "a burst to a chat whose answer never ends is over in time, and each of its events goes out again later" do
    @server = RawServer.new { |client| client.readpartial(10_000) && client.write(OK) && RawServer.drip(client, "x-a: 1\r\n") }
    destination = Destination::Mattermost.create!(name: "ops", webhook_url: "#{@server.url}/hooks/a")
    first = delivery_of(destination, { "mode" => "javascript", "code" => "return { text: body.text }" }, text: "one")
    second = sources(:github).events.create!(headers: {}, body: { text: "two" }.to_json).deliveries.find_by!(connection: first.connection)
    first.connection.update!(bundle_over: 3)
    Delivery.where(id: [ first, second ]).update_all(bundle_at: 1.second.ago, next_attempt_at: 1.second.ago)

    in_time { first.reload.deliver }

    [ first, second ].each { assert_tried_again it, "Mattermost did not answer in time." }
    assert_match "2 events from github", second.attempts.sole.request_body
  end

  test "a password mail to a server that stops answering ends at the read timeout, and goes out again later" do
    use_mail_server PasswordsMailer, { greeting: "" }, read_timeout: 1
    PasswordsMailer.reset(users(:one)).deliver_later

    in_time { perform_enqueued_jobs }

    assert_enqueued_jobs 1
  end

  # Each answer comes well within the read timeout, and all of them together take longer than the deadline of a request.
  test "a mail to a server that is slow and honest goes out once" do
    destination = Destination::Mail.create!(name: "team", address: "team@example.com")
    use_mail_server DestinationMailer, {}, pause: 0.3
    delivery = delivery_of(destination, A_MAIL)

    DeliveryJob.perform_now(delivery.id)

    assert_equal [ "delivered", 250 ], [ delivery.reload.status, delivery.attempts.sole.response_code ]
    assert_operator delivery.attempts.sole.duration, :>, 1000
    assert_equal [ 1, 1 ], [ @taken, @server.clients.size ]
  end

  test "a password mail to a server that is slow and honest goes out once" do
    use_mail_server PasswordsMailer, {}, pause: 0.3
    PasswordsMailer.reset(users(:one)).deliver_later

    perform_enqueued_jobs

    assert_no_enqueued_jobs
    assert_equal [ 1, 1 ], [ @taken, @server.clients.size ]
  end

  test "Send test to a mail server that never stops talking ends while the person still waits" do
    destination = Destination::Mail.create!(name: "team", address: "team@example.com")
    use_mail_server DestinationMailer, { greeting: "220-fake\r\n" }
    event = sources(:github).events.create!(headers: {}, body: "{}")

    result = in_time { stub_const(TestDelivery, :TIME_LIMIT, 0.5) { TestDelivery.new(destination:, event:, transform: A_MAIL).deliver } }

    assert_equal [ "error", "The mail server did not answer in time." ], [ result.status, result.text ]
  end

  test "the confirmation of a subscription ends in time, and is tried again" do
    @server = RawServer.new { |client| client.write(OK) && RawServer.drip(client, "x-a: 1\r\n") }
    check = sources(:github).url_checks.create!(kind: "sns", request_method: "POST", status: 200, passed: false, note: "It asked.", confirm_url: @server.url)

    in_time { perform_enqueued_jobs }

    assert check.reload.confirm_url
    assert_enqueued_jobs 1
  end

  test "requests that share a deadline have only what is left of it" do
    stub_limit 10

    Deadline.within(0.3) do
      assert_equal :answer, Deadline.enforce { :answer }
      assert_raises(Timeout::Error) { in_time { Deadline.enforce { sleep } } }
      assert_raises(Timeout::Error) { Deadline.enforce { flunk "It asks once more after the time is over." } }
    end
    assert_equal :answer, Deadline.enforce { :answer }
  end

  private
    def stub_limit(limit)
      @limit ||= Deadline::LIMIT
      silence_warnings { Deadline.const_set(:LIMIT, limit) }
    end

    # Far below the next limit that could end a wait, which is 5 seconds, and far enough above the deadline for a slow machine.
    def in_time
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      Timeout.timeout(15) { yield }
    ensure
      assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, :<, 4
    end

    def delivery_to(scheme: "http", text: "hello", &talk)
      @server = RawServer.new(&talk)
      destination = Destination::Http.create!(name: "billing", url: "#{scheme}://127.0.0.1:#{@server.port}/hooks")

      delivery_of destination, { "mode" => "javascript", "code" => "return { body: body.text }" }, text:
    end

    def delivery_of(destination, transform, **body)
      connection = Connection.create!(source: sources(:github), destination:, transform:)
      sources(:github).events.create!(headers: {}, body: body.to_json).deliveries.find_by!(connection:)
    end

    def assert_tried_again(delivery, error)
      attempt = delivery.reload.attempts.sole

      assert_equal [ "pending", error, nil ], [ delivery.status, attempt.error, attempt.response_code ]
      assert_operator delivery.next_attempt_at, :>, Time.current
      assert_equal 1, @server.clients.size
    end

    # An SMTP server that answers as it should, after a pause, but for the commands that it has a drip for.
    def use_mail_server(mailer, drips, pause: 0, read_timeout: 30)
      @taken = 0
      @server = RawServer.new do |client|
        answer = ->(command, right) { drips.key?(command) ? RawServer.drip(client, drips[command]) : sleep(pause) && client.write(right) }

        answer.call :greeting, "220 fake\r\n"
        while line = client.gets
          case command = line[/\A\w+/].upcase
          when "DATA"
            client.write "354 Go on\r\n"
            nil until client.gets == ".\r\n"
            @taken += 1
            answer.call ".", "250 Queued\r\n"
          when "QUIT" then answer.call command, "221 Bye\r\n"
          else answer.call command, "250 OK\r\n"
          end
        end
      end
      @mailer = mailer
      mailer.delivery_method = :smtp
      mailer.smtp_settings = { address: "127.0.0.1", port: @server.port, read_timeout: }
    end
end
