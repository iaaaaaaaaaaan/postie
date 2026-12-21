require "test_helper"
require "puma/configuration"
require "puma/server"

class PumaTest < ActiveSupport::TestCase
  setup do
    @token = sources(:github).token
    @puma_log = StringIO.new
    config = Puma::Configuration.new(config_files: [ Rails.root.join("config/puma.rb").to_s ]).tap(&:load).tap(&:clamp)
    @server = Puma::Server.new(Rails.application, nil, log_writer: Puma::LogWriter.new(@puma_log, @puma_log), **config.options.final_options.slice(:supported_http_methods))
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

  private
    def answer_to(request_line, port)
      TCPSocket.open("127.0.0.1", port) do |socket|
        socket.write "#{request_line}\r\nHost: example.com\r\nConnection: close\r\n\r\n"
        socket.gets
      end
    end
end
