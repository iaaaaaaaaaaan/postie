require_relative "load_test_case"

class DatabaseOutageTest < LoadTestCase
  # Stands between postie and the database server of the tests, so that the database goes away for this postie alone.
  class Proxy
    attr_reader :url

    def initialize(server)
      @server, @port = server, 0
      come_back
      @url = server.dup.tap { it.host, it.port, it.userinfo = "127.0.0.1", @port, server.userinfo }
    end

    def come_back
      @listener = TCPServer.new("127.0.0.1", @port)
      @port = @listener.local_address.ip_port
      @sockets = []
      @threads = [ Thread.new { loop { relay @listener.accept } } ]
    end

    def go_away
      @threads.each(&:kill).each(&:join)
      [ @listener, *@sockets ].each(&:close)
    end

    private
      def relay(client)
        database = TCPSocket.new(@server.host, @server.port)
        @sockets.push client, database
        @threads.push pump(client, database), pump(database, client)
      end

      def pump(from, to)
        Thread.new do
          IO.copy_stream from, to
        rescue SystemCallError, IOError
          nil # The other side left.
        ensure
          to.close
        end
      end
  end

  test "postie answers 500 while its database is away, and takes webhooks again once it is back" do
    database = Proxy.new(RunningPostie::DATABASE_SERVER)
    endpoint = start_endpoint
    start_postie(database_server: database.url)
    url = @postie.connect(endpoint.url)

    bodies = pushes(140)
    sender = Thread.new { send_webhooks(url, bodies, per_second: 2) }
    sleep 20.25 # between two webhooks
    database.go_away
    away_at = now
    sleep 30
    back_at = now
    database.come_back
    before, during, after = sender.value.slice_when { |one, next_one| [ away_at, back_at ].any? { (one.at..next_one.at).cover?(it) } }.to_a

    assert_equal [ [ 202 ], [ 500 ], [ 202 ] ], [ before, during, after ].map { |webhooks| webhooks.map(&:status).uniq }
    assert_all_arrive before + after, endpoint, within: RECOVERED
    sleep 5 # One too many would come by then.
    report "Answers while the database is away", during.map(&:wait)
    report "Messages once it is back", endpoint.waits(after)
    assert_only_repeats endpoint.messages.select { it.at.between?(away_at - 1, away_at) }, endpoint
  end
end
