require "puma"
require "puma/server"

# Stands in for the address where AWS confirms a subscription.
class FakeSns
  attr_reader :url, :visits

  def initialize(*answers)
    @answers = answers
    @visits = Queue.new
    @server = Puma::Server.new(method(:receive), nil, log_writer: Puma::LogWriter.null)
    @url = "http://127.0.0.1:#{@server.add_tcp_listener("127.0.0.1", 0).local_address.ip_port}"
    @server.run
  end

  def stop
    @server.stop(true)
  end

  private
    def receive(env)
      @visits << "#{env["REQUEST_METHOD"]} #{env["PATH_INFO"]}?#{env["QUERY_STRING"]}"
      status = @answers.many? ? @answers.shift : @answers.first

      [ status, (status == 302 ? { "location" => "#{@url}/elsewhere" } : {}), [ "<ConfirmSubscriptionResponse/>" ] ]
    end
end
