require "test_helpers/raw_server"

# A metadata service of a cloud on 127.0.0.1, which gives credentials to whatever asks, as a real one does. It keeps the
# bytes that came over each connection.
class FakeMetadataService
  CREDENTIALS = %({"AccessKeyId":"ASIAFAKE","SecretAccessKey":"fake","Token":"fake"})

  def initialize
    @connections = Queue.new
    @server = RawServer.new { |client| serve(client) }
  end

  # By name, so that postie learns the address only when it connects.
  def url = "http://localhost:#{port}"

  def port = @server.port

  # The bytes of the next connection, or nil when none comes within a second.
  def connection = @connections.pop(timeout: 1)

  def stop = @server.stop

  private
    # The bytes are kept before the answer goes out, so the bytes of a request that got an answer are here already.
    def serve(client)
      bytes = begin
        client.readpartial(64.kilobytes)
      rescue EOFError, Errno::ECONNRESET # closed without a byte
        ""
      end
      @connections << bytes
      client.write "HTTP/1.1 200 OK\r\ncontent-type: application/json\r\ncontent-length: #{CREDENTIALS.bytesize}\r\nconnection: close\r\n\r\n#{CREDENTIALS}" unless bytes.empty?
    end
end
