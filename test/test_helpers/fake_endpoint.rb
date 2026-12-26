require "puma"
require "puma/server"

# An HTTP endpoint on 127.0.0.1 that keeps each request as it came, with the raw bytes of its body.
class FakeEndpoint
  Received = Data.define(:method, :path, :headers, :body)

  attr_reader :url, :requests

  def initialize(**server, &answer)
    @answer = answer || ->(_) { [ 200, {}, [ "ok" ] ] }
    @requests = Queue.new
    @server = Puma::Server.new(method(:receive), nil, log_writer: Puma::LogWriter.null, **server)
    @url = "http://127.0.0.1:#{@server.add_tcp_listener("127.0.0.1", 0).local_address.ip_port}"
    @server.run
  end

  def stop
    @server.stop(true)
  end

  private
    def receive(env)
      headers = env.filter_map { |name, value| [ name.delete_prefix("HTTP_").tr("_", "-").downcase, value ] if name.start_with?("HTTP_") || name == "CONTENT_TYPE" }.to_h
      request = Received.new(env["REQUEST_METHOD"], env["REQUEST_URI"], headers, env["rack.input"].read)
      @requests << request

      @answer.call(request)
    end
end
