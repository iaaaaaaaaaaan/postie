require "test_helper"
require "test_helpers/raw_server"

# Each of these answers sends something all the time, or leaves postie waiting where no other limit counts. So without the
# deadline each of them holds postie for much longer, and most without end.
class DeadlineTest < ActiveJob::TestCase
  OK = "HTTP/1.1 200 OK\r\n"
  A_MAIL = { "mode" => "javascript", "code" => "return { subject: 'a', text: 'b' }" }

  # A mail server has its own limit. Each test that needs the two apart sets it.
  setup { stub_limits 1, mail: 1 }

  teardown do
    stub_limits @limits[:http], mail: @limits[:mail]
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

  {
    "a greeting that never ends" => { greeting: "220-fake\r\n" },
    "an answer to EHLO that never ends" => { "EHLO" => "250-fake\r\n" },
    "an answer to the mail that never ends" => { "." => "250-Queued\r\n" },
    "a goodbye that never ends" => { "QUIT" => "221-Bye\r\n" },
    "no answer to the mail" => { "." => "" }
  }.each do |problem, drips|
    test "a mail to a server with #{problem} ends in time, and goes out again later" do
      destination = Destination::Mail.create!(name: "team", address: "team@example.com")
      use_mail_server DestinationMailer, drips
      delivery = delivery_of(destination, A_MAIL)

      in_time { DeliveryJob.perform_now(delivery.id) }

      assert_tried_again delivery, "The mail server did not answer in time."
    end
  end

  test "a password mail ends in time, and goes out again later" do
    use_mail_server PasswordsMailer, { greeting: "220-fake\r\n" }
    PasswordsMailer.reset(users(:one)).deliver_later

    in_time { perform_enqueued_jobs }

    assert_enqueued_jobs 1
  end

  # Each answer takes a while, and all of them together take longer than any other destination gets.
  test "a mail to a server that is slow and honest goes out once" do
    stub_limits 1, mail: 10
    destination = Destination::Mail.create!(name: "team", address: "team@example.com")
    use_mail_server DestinationMailer, {}, pause: 0.3
    delivery = delivery_of(destination, A_MAIL)

    DeliveryJob.perform_now(delivery.id)

    assert_equal [ "delivered", 250 ], [ delivery.reload.status, delivery.attempts.sole.response_code ]
    assert_operator delivery.attempts.sole.duration, :>, 1000
    assert_equal [ 1, 1 ], [ @taken, @server.clients.size ]
  end

  test "a password mail to a server that is slow and honest goes out once" do
    stub_limits 1, mail: 10
    use_mail_server PasswordsMailer, {}, pause: 0.3
    PasswordsMailer.reset(users(:one)).deliver_later

    perform_enqueued_jobs

    assert_no_enqueued_jobs
    assert_equal [ 1, 1 ], [ @taken, @server.clients.size ]
  end

  test "Send test to a slow mail server ends while the person still waits" do
    stub_limits 1, mail: 10
    destination = Destination::Mail.create!(name: "team", address: "team@example.com")
    use_mail_server DestinationMailer, {}, pause: 0.3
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
    stub_limits 10

    Deadline.within(0.3) do
      assert_equal :answer, Deadline.enforce { :answer }
      assert_raises(Timeout::Error) { in_time { Deadline.enforce { sleep } } }
      assert_raises(Timeout::Error) { Deadline.enforce { flunk "It asks once more after the time is over." } }
    end
    assert_equal :answer, Deadline.enforce { :answer }
  end

  test "a request that has no time left does not go out, and the attempt says so" do
    @server = RawServer.new { |client| client.write(OK) }
    destination = Destination::Http.create!(name: "billing", url: @server.url)

    outcome = Deadline.within(0) { destination.deliver(Destination::Message.new(id: "postie-7", payload: { "body" => "a" }, event: events(:push))) }

    assert_instance_of Destination::Retry, outcome
    assert_equal "The requests before this one took all the time of this try, so postie did not send it.", outcome.exchange.error
    assert_equal 0, @server.clients.size
  end

  private
    def stub_limits(http, mail: http)
      @limits ||= { http: Deadline::LIMIT, mail: ApplicationMailer::TIME_LIMIT }
      silence_warnings { Deadline.const_set(:LIMIT, http) && ApplicationMailer.const_set(:TIME_LIMIT, mail) }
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
    def use_mail_server(mailer, drips, pause: 0)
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
      mailer.smtp_settings = { address: "127.0.0.1", port: @server.port, read_timeout: 30 }
    end
end
