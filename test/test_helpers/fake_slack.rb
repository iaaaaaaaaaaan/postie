require "json"
require "puma"
require "puma/server"

class FakeSlack
  attr_reader :url, :messages

  def initialize(log: nil, &answer)
    @answer = answer || method(:answer_by_path)
    @log = log
    @messages = Queue.new
    @limit = Mutex.new
    @refused = Hash.new(0)
    @server = Puma::Server.new(method(:receive), nil, log_writer: Puma::LogWriter.null)
    @url = "http://127.0.0.1:#{@server.add_tcp_listener("127.0.0.1", 0).local_address.ip_port}"
    @server.run
  end

  def stop
    @server.stop(true)
  end

  private
    def receive(env)
      body = env["rack.input"].read.force_encoding(Encoding::UTF_8)
      message = JSON.parse(body)
      @messages << message

      (challenge_of(message) || @answer.call(env)).tap do |status, *|
        @log&.puts JSON.generate(at: Time.now.utc.iso8601(3), status:, message:, **request_of(env), **signed(env, body))
      end
    end

    # An AI agent sends this back before it gets events.
    def challenge_of(message)
      [ 200, {}, [ JSON.generate(challenge: message["challenge"]) ] ] if message.is_a?(Hash) && message["type"] == "verification"
    end

    # The chats whose answer names the message, so a follow-up can join its thread.
    THREADED = %r{\A(?:/down/\d+/[\w-]+)?/(?:bot[^/]+/sendMessage|v1/spaces/|_matrix/client/)}

    def request_of(env)
      env["PATH_INFO"].match?(THREADED) ? { request: "#{env["REQUEST_METHOD"]} #{env["REQUEST_URI"]}" } : {}
    end

    # What an HTTP endpoint needs to check a request of postie, which Slack does not get.
    def signed(env, body)
      return {} unless env.key?("HTTP_WEBHOOK_ID")

      { path: env["PATH_INFO"], id: env["HTTP_WEBHOOK_ID"], timestamp: env["HTTP_WEBHOOK_TIMESTAMP"], signature: env["HTTP_WEBHOOK_SIGNATURE"], authorization: env["HTTP_AUTHORIZATION"], body: }
    end

    def answer_by_path(env)
      case env["PATH_INFO"]
      when %r{\A/status/(\d{3})\z} then [ $1.to_i, {}, [ "no_service" ] ]
      when %r{\A/slow/(\d+)\z} then sleep($1.to_i).then { ok }
      when %r{\A/down/(\d+)/[\w-]+} then refuse($&, $1.to_i) ? [ 503, {}, [ "no_service" ] ] : taken(env)
      when %r{\A/limited\z} then take_one_a_second ? ok : [ 429, { "retry-after" => "1" }, [ "rate_limited" ] ]
      else taken(env)
      end
    end

    def taken(env) = env["PATH_INFO"].match?(THREADED) ? named : ok
    def ok = [ 200, {}, [ "ok" ] ]

    def named
      id = @limit.synchronize { @named = @named.to_i + 1 }
      [ 200, {}, [ JSON.generate(ok: true, result: { message_id: id }, event_id: "$#{id}:example.org", thread: { name: "spaces/A/threads/#{id}" }) ] ]
    end

    def refuse(path, times)
      @limit.synchronize { (@refused[path] += 1) <= times }
    end

    def take_one_a_second
      @limit.synchronize do
        now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        @taken_at = now if @taken_at.nil? || now - @taken_at >= 1
      end
    end
end
