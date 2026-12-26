require "json"
require "puma"
require "puma/server"

# Slack on 127.0.0.1. A block answers, or else the path says what the answer is.
class FakeSlack
  attr_reader :url, :messages

  def initialize(&answer)
    @answer = answer || method(:answer_by_path)
    @messages = Queue.new
    @server = Puma::Server.new(method(:receive), nil, log_writer: Puma::LogWriter.null)
    @url = "http://127.0.0.1:#{@server.add_tcp_listener("127.0.0.1", 0).local_address.ip_port}"
    @server.run
  end

  def stop
    @server.stop(true)
  end

  private
    def receive(env)
      message = JSON.parse(env["rack.input"].read)
      @messages << message

      @answer.call(env.merge("message" => message))
    end

    def answer_by_path(env)
      case env["PATH_INFO"]
      when %r{\A/status/(\d{3})\z} then [ $1.to_i, {}, [ "no_service" ] ]
      when %r{\A/slow/(\d+)\z} then sleep($1.to_i).then { [ 200, {}, [ "ok" ] ] }
      else [ 200, {}, [ "ok" ] ]
      end
    end
end
