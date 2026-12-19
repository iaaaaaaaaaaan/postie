require "socket"

# A server on 127.0.0.1 that talks to each client byte for byte as its block does, for what no real server does.
class RawServer
  attr_reader :port, :clients

  # One small piece after the other, for as long as the other side listens.
  def self.drip(client, piece)
    loop do
      client.write piece
      sleep 0.05
    end
  end

  def initialize(&talk)
    @server = TCPServer.new("127.0.0.1", 0)
    @port = @server.local_address.ip_port
    @clients = Queue.new
    @threads = [ Thread.new { loop { serve(@server.accept, talk) } } ]
  end

  def url = "http://127.0.0.1:#{port}"

  def stop
    @threads.reverse_each { it.kill.join }
    @server.close
  end

  private
    def serve(client, talk)
      @clients << client
      @threads << Thread.new do
        talk.call client
      rescue SystemCallError, IOError
        nil # The other side left.
      ensure
        client.close
      end
    end
end
