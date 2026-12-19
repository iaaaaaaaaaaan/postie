require "test_helper"
require "puma/configuration"

class PumaTest < ActiveSupport::TestCase
  test "a method that nobody knows gets 405, and the log has no token" do
    token = sources(:github).token
    puma_log = StringIO.new
    config = Puma::Configuration.new(config_files: [ Rails.root.join("config/puma.rb").to_s ]).tap(&:load).tap(&:clamp)
    server = Puma::Server.new(Rails.application, nil, log_writer: Puma::LogWriter.new(puma_log, puma_log), **config.options.final_options.slice(:supported_http_methods))
    port = server.add_tcp_listener("127.0.0.1", 0).local_address.ip_port
    server.run

    rails_log = capture_log do
      %w[ PROPFIND FOO ].each do |method|
        assert_match(/ 405 /, answer_to("#{method} /hooks/#{token} HTTP/1.1", port), method)
      end
    end

    assert_match "PROPFIND", rails_log
    assert_no_match token, rails_log
    assert_empty puma_log.string
  ensure
    server&.stop(true)
  end

  private
    def answer_to(request_line, port)
      TCPSocket.open("127.0.0.1", port) do |socket|
        socket.write "#{request_line}\r\nHost: example.com\r\nConnection: close\r\n\r\n"
        socket.gets
      end
    end
end
