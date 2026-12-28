require "test_helper"
require "puma/configuration"
require "puma/server"
require "test_helpers/raw_server"
require "test_helpers/sns_test_helper"

class PumaTest < ActionDispatch::IntegrationTest
  include SnsTestHelper

  LONGEST_WAIT = 10.seconds

  setup do
    @token = sources(:github).token
    @puma_log = StringIO.new
    config = Puma::Configuration.new(config_files: [ Rails.root.join("config/puma.rb").to_s ]).tap(&:load).tap(&:clamp)
    names = %i[ supported_http_methods min_threads max_threads max_io_threads ]
    @options = config.options.final_options.slice(*names)
    log_writer = Puma::LogWriter.new(@puma_log, @puma_log)
    @server = Puma::Server.new(Rails.application, nil, log_writer:, **@options)
    @port = @server.add_tcp_listener("127.0.0.1", 0).local_address.ip_port
    @server.run
  end

  teardown { @server.stop(true) }

  test "a method that Puma does not know gets 501, and the log has no token" do
    password_token = users(:one).password_reset_token
    rails_log = capture_log do
      %W[ /hooks/#{@token} /passwords/#{password_token}/edit ].product(%w[ PROPFIND FOO ]).each do |path, method|
        assert_match(/ 501 /, answer_to("#{method} #{path} HTTP/1.1", @port), "#{method} #{path}")
      end
    end
    @server.stop(true)

    assert_empty rails_log
    assert_equal 4, @puma_log.string.scan("method is not supported").size
    assert_match '"FOO /hooks/[FILTERED]"', @puma_log.string
    assert_match '"PROPFIND /passwords/[FILTERED]"', @puma_log.string
    assert_no_match @token, @puma_log.string
    assert_no_match password_token, @puma_log.string
  end

  test "a request that Puma cannot read is in the log without its token" do
    [ "/hooks/#{@token}?x=#{"a" * 11.kilobytes}", "//passwords/#{@token}/edit?x=#{"a" * 11.kilobytes}", "/hooks/#{@token} HTTP/1.1\r\nContent-Length: abc", "/hooks/#{@token} HTTP/1.1\r\nBad Header" ].each do |request|
      assert_match(/ 400 /, answer_to("POST #{request} HTTP/1.1", @port), request.truncate(60))
    end
    @server.stop(true)

    assert_equal 4, @puma_log.string.scan("malformed request").size
    assert_match '"POST /hooks/[FILTERED]"', @puma_log.string
    assert_no_match @token, @puma_log.string
  end

  test "a request with a bad header is in the log without its headers" do
    answer = answer_to("POST /hooks/#{@token} HTTP/1.1\r\nAuthorization: Bearer a-secret\r\nBad Header", @port)
    @server.stop(true)

    assert_match(/ 400 /, answer)
    assert_match "Bad headers", @puma_log.string
    assert_no_match(/a-secret|example\.com/, @puma_log.string)
  end

  test "postie answers while more people than Puma has threads wait for an endpoint" do
    endpoint = RawServer.new { sleep }
    destination = Destination::Http.create!(name: "silent", url: endpoint.url)
    connection = Connection.create!(source: sources(:github), destination:, transform: Transform.starter("http"))
    form = { draft: { event_id: events(:push).id, began_from: connection.reload.setup_digest } }.to_query

    test = "/projects/#{connection.project_id}/connections/#{connection.id}/draft/test"
    waiting = open_more_requests_than_puma_has_threads("POST #{test}", form)
    Timeout.timeout(LONGEST_WAIT / 2) { waiting.each { endpoint.clients.pop } }

    assert_postie_answers
  ensure
    waiting&.each(&:close)
    endpoint.stop
  end

  test "postie answers while more people than Puma has threads load a large file on a slow line" do
    body = { note: "x" * 10.megabytes }.to_json
    event = sources(:github).events.create!(headers: {}, body:)

    body_of_event = "/projects/#{event.source.project_id}/events/#{event.id}/body"
    waiting = open_more_requests_than_puma_has_threads("GET #{body_of_event}")
    heads = Timeout.timeout(LONGEST_WAIT / 2) { waiting.map { it.gets("\r\n\r\n") } }

    heads.each { assert_match "content-length: #{body.bytesize}\r\n", it }
    assert_postie_answers
  ensure
    waiting&.each(&:close)
  end

  test "postie answers while more messages of Amazon SNS than Puma has threads wait for a certificate" do
    aws_goes_on = Queue.new
    start_aws { aws_goes_on.pop }
    source = Source.create!(name: "Alarms", kind: "sns")

    stub_const(Source::SnsCertificate, :TIME_LIMIT, 1.minute) do
      waiting = Array.new(@options[:max_threads] + 1) { open_webhook(source, notification) }
      Timeout.timeout(LONGEST_WAIT / 2) { waiting.each { aws.asked.pop } }

      assert_postie_answers
      aws_goes_on.close
      waiting.each { |socket| assert_match " 202 ", socket.gets }
    ensure
      aws_goes_on.close
      waiting&.each(&:close)
    end
  end

  private
    def open_webhook(source, webhook)
      headers = { "host" => "example.com", "content-length" => webhook.size, **webhook.headers }
      head = headers.map { |name, value| "#{name}: #{value}\r\n" }.join

      TCPSocket.new("127.0.0.1", @port).tap do |socket|
        socket.write "POST /hooks/#{source.token} HTTP/1.1\r\n#{head}\r\n#{webhook.body}"
      end
    end

    def open_more_requests_than_puma_has_threads(request, form = "")
      sign_in_as users(:one)
      Array.new(@options[:max_threads] + 1) { open_request(request, form) }
    end

    def open_request(request, form)
      head = <<~HTTP
        #{request} HTTP/1.1
        Host: example.com
        User-Agent: test
        Cookie: session_id=#{CGI.escape(cookies["session_id"])}
        Content-Type: application/x-www-form-urlencoded
        Content-Length: #{form.bytesize}

      HTTP
      socket = TCPSocket.new("127.0.0.1", @port)
      socket.write head.gsub("\n", "\r\n"), form
      socket
    end

    def assert_postie_answers
      answer = Timeout.timeout(LONGEST_WAIT / 2) { answer_to("GET /up HTTP/1.1", @port) }
      assert_match " 200 ", answer
    end

    def answer_to(request_line, port)
      TCPSocket.open("127.0.0.1", port) do |socket|
        socket.write "#{request_line}\r\nHost: example.com\r\nConnection: close\r\n\r\n"
        socket.gets
      end
    end
end
