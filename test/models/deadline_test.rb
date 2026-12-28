require "test_helper"
require "test_helpers/raw_server"

# Each of these answers sends something all the time, or leaves postie waiting where no other limit counts. So without the
# deadline each of them holds postie for much longer, and most without end. A mail has no deadline, since a mail server can take
# it after postie has left.
class DeadlineTest < ActiveJob::TestCase
  OK = "HTTP/1.1 200 OK\r\n"

  teardown do
    @server&.stop
    PasswordsMailer.delivery_method = :test
  end

  {
    "headers that never end" => [ OK, "x-a: 1\r\n" ],
    "half a chunk" => [ "#{OK}transfer-encoding: chunked\r\n\r\nff\r\nhalf", "" ]
  }.each do |answer, (start, piece)|
    test "a delivery to an endpoint that sends #{answer} ends in time, and goes out again later" do
      delivery = delivery_to { |client| client.readpartial(10_000) && client.write(start) && RawServer.drip(client, piece) }

      in_time { DeliveryJob.perform_now(delivery.target.id) }

      assert_tried_again delivery, "The endpoint did not answer in time."
    end
  end

  test "a delivery to an endpoint that takes the request a little at a time ends in time" do
    delivery = delivery_to(text: "a" * 3.megabytes) { |client| loop { client.readpartial(10_000) && sleep(0.05) } }

    in_time { DeliveryJob.perform_now(delivery.target.id) }

    assert_tried_again delivery, "The endpoint did not answer in time."
  end

  test "a delivery to an endpoint that never agrees on a secure connection ends in time" do
    delivery = delivery_to(scheme: "https") { sleep }

    in_time { DeliveryJob.perform_now(delivery.target.id) }

    assert_tried_again delivery, "The endpoint did not answer in time."
  end

  # Each answer comes well within the read timeout, and all of them together take longer than the deadline of a request.
  test "a password mail to a server that is slow and honest goes out once" do
    use_mail_server pause: 0.3
    PasswordsMailer.reset(users(:one)).deliver_later

    stub_const(Deadline, :LIMIT, 1) { perform_enqueued_jobs }

    assert_no_enqueued_jobs
    assert_equal [ 1, 1 ], [ @taken, @server.clients.size ]
  end

  test "the confirmation of a subscription ends in time, and is tried again" do
    @server = RawServer.new { |client| client.write(OK) && RawServer.drip(client, "x-a: 1\r\n") }
    check = sources(:github).url_checks.create!(kind: "sns", request_method: "POST", status: 200, passed: false, note: "It asked.", confirm_url: @server.url)

    in_time { perform_enqueued_jobs }

    assert check.reload.confirm_url
    assert_enqueued_jobs 1
  end

  private
    # Far below the next limit that could end a wait, which is 5 seconds, and far enough above the deadline for a slow machine.
    def in_time(limit: 1)
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      stub_const(Deadline, :LIMIT, limit) { Timeout.timeout(15) { yield } }
    ensure
      assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, :<, 4
    end

    def delivery_to(scheme: "http", text: "hello", &talk)
      @server = RawServer.new(&talk)
      destination = Destination::Http.create!(name: "billing", url: "#{scheme}://127.0.0.1:#{@server.port}/hooks")
      connection = Connection.create!(source: sources(:github), destination:, transform: posting({ path: "body.text" }))

      sources(:github).events.create!(headers: {}, body: { text: }.to_json).deliveries.find_by!(connection:)
    end

    def assert_tried_again(delivery, error)
      attempt = delivery.reload.attempts.sole

      assert_equal [ "pending", error, nil ], [ delivery.status, attempt.error, attempt.response_code ]
      assert_operator delivery.next_attempt_at, :>, Time.current
      assert_equal 1, @server.clients.size
    end

    # An SMTP server that answers as it should, after a pause.
    def use_mail_server(pause:)
      @taken = 0
      @server = RawServer.new do |client|
        answer = ->(right) { sleep(pause) && client.write("#{right}\r\n") }

        answer.call "220 fake"
        while line = client.gets
          case line[/\A\w+/].upcase
          when "DATA"
            client.write "354 Go on\r\n"
            nil until client.gets == ".\r\n"
            @taken += 1
            answer.call "250 Queued"
          when "QUIT" then answer.call "221 Bye"
          else answer.call "250 OK"
          end
        end
      end
      PasswordsMailer.delivery_method = :smtp
      PasswordsMailer.smtp_settings = { address: "127.0.0.1", port: @server.port, read_timeout: 30 }
    end
end
