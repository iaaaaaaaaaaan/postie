require "json"
require "puma"
require "puma/server"

class FakeSlack
  attr_reader :url, :messages

  def initialize(&answer)
    @answer = answer || method(:status_in_path)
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
      @messages << JSON.parse(env["rack.input"].read)
      @answer.call(env)
    end

    def status_in_path(env)
      status = env["PATH_INFO"][%r{\A/status/(\d{3})\z}, 1]

      status ? [ status.to_i, {}, [ "no_service" ] ] : [ 200, {}, [ "ok" ] ]
    end
end
