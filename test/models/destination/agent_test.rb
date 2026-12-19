require "test_helper"
require "test_helpers/agent_test_helper"
require "test_helpers/queue_test_helper"

class Destination::AgentTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper
  include AgentTestHelper
  include QueueTestHelper

  setup do
    freeze_time
    @agent = create_agent
  end

  test "its token is made once, is nowhere in the database, and a new one ends the old one" do
    token = @agent.new_access_token
    assert_match(/\Apmcp_\w{40}\z/, token)
    assert_equal @agent, Destination::Agent.signed_in_with(token)
    assert_nil Destination::Agent.find(@agent.id).new_access_token
    assert_no_match token, Destination.lease_connection.select_rows("SELECT * FROM destinations").join(" ")
    assert_not_includes @agent.config.to_s, token

    @agent.replace_access_token
    assert_nil Destination::Agent.signed_in_with(token)
    assert_equal @agent, Destination::Agent.signed_in_with(@agent.new_access_token)
    assert_nil Destination::Agent.signed_in_with(@agent.access_token_digest)
  end

  test "what it acts as is one login or several, with commas between them" do
    [ "", "release-bot", "my.agent_1", "release-bot[bot], ana,1201" ].each { assert Destination::Agent.new(name: "a", acts_as: it).valid?, it }
    [ "two words", "a,,b", "@ana", "a[b]", "a," ].each do |acts_as|
      assert_equal [ "Acts as must be logins with commas between them. A login has letters, digits, dots, dashes and underscores, like release-bot" ],
        Destination::Agent.new(name: "a", acts_as:).tap(&:validate).errors.full_messages
    end
  end

  test "a delivery is one event of the protocol, signed with the secret that the agent gave, the same on every try" do
    answers = [ [ 503, {}, [] ], [ 204, {}, [] ] ]
    endpoint = start_agent_endpoint { answers.shift }
    subscription = subscription_of(@agent, "#{endpoint.url}/hooks?key=a-secret")
    event = receive(app: "api", version: "1.2.0")
    run_jobs_for 10.minutes

    first, second = Array.new(2) { endpoint.requests.pop(true) }
    [ first, second ].each { assert signed?(it, SECRET) }
    assert_equal [ "POST", "/hooks?key=a-secret", "application/json", subscription.uid ], [ second.method, second.path, *second.headers.values_at("content-type", "x-mcp-subscription-id") ]
    assert_equal({ "eventId" => "postie-event-#{event.id}", "name" => "webhook.received", "timestamp" => event.received_at, "data" => { "app" => "api", "version" => "1.2.0" }, "cursor" => nil }, JSON.parse(second.body))

    assert_match(/\Amsg_\h{64}\z/, first.headers["webhook-id"])
    assert_equal first.headers["webhook-id"], second.headers["webhook-id"]
    assert_not_equal first.headers["webhook-timestamp"], second.headers["webhook-timestamp"]
    assert_equal "POST #{endpoint.url}/hooks?key=••••••••", subscription.deliveries.sole.attempts.last.request_line
  end

  test "each subscription gets its own id for the same event, and the same event" do
    endpoint = start_agent_endpoint
    [ "/a", "/b" ].each { subscription_of(@agent, "#{endpoint.url}#{it}") }
    receive n: 1
    run_due_jobs

    a, b = Array.new(2) { endpoint.requests.pop(true) }
    assert_not_equal(*[ a, b ].map { it.headers["webhook-id"] })
    assert_equal(*[ a, b ].map { JSON.parse(it.body)["eventId"] })
  end

  test "for a while after a new secret, the old one signs too" do
    endpoint = start_agent_endpoint
    subscription = subscription_of(@agent, "#{endpoint.url}/")
    subscription.renew(secret: OTHER_SECRET, ends_at: nil)
    receive n: 1
    run_due_jobs
    request = endpoint.requests.pop(true)
    assert signed?(request, SECRET) && signed?(request, OTHER_SECRET)

    subscription.renew(secret: OTHER_SECRET, ends_at: nil)
    travel 11.minutes
    receive n: 2
    run_due_jobs
    request = endpoint.requests.pop(true)
    assert signed?(request, OTHER_SECRET) && !signed?(request, SECRET)
  end

  [ 410, 413 ].each do |status|
    test "an answer of #{status} ends that event and nothing else" do
      endpoint = start_agent_endpoint { |request| [ JSON.parse(request.body)["data"]["n"] == 1 ? status : 204, {}, [] ] }
      subscription = subscription_of(@agent, "#{endpoint.url}/")
      (1..3).each { receive n: it }
      run_jobs_for 1.hour

      assert_equal %w[ failed delivered delivered ], subscription.deliveries.order(:id).pluck(:status)
      assert_equal 3, endpoint.requests.size
      assert subscription.reload.approved?
      assert @agent.reload.up?
    end
  end

  [ 302, 400, 401, 404, 425, 500 ].each do |status|
    test "after an answer of #{status} the event goes again" do
      endpoint = start_agent_endpoint { [ status, { "location" => "http://127.0.0.1:9/elsewhere" }, [] ] }
      subscription = subscription_of(@agent, "#{endpoint.url}/")
      receive n: 1
      run_due_jobs

      assert subscription.deliveries.sole.pending?
      assert_equal 1, endpoint.requests.size, "a redirect is not followed"
    end
  end

  test "an answer in words" do
    {
      204 => "The agent answered 204 No Content.",
      301 => "The agent answered 301 Moved Permanently. It points to another URL, and postie follows no redirect. The agent has to subscribe with the URL that it points to.",
      401 => "The agent answered 401 Unauthorized. It did not take the signature of postie. The agent can subscribe again with a new secret.",
      410 => "The agent answered 410 Gone. It turned this event away on purpose, so postie does not try it again.",
      503 => "The agent answered 503 Service Unavailable. It failed on its side."
    }.each { |code, words| assert_equal words, @agent.explain(code) }
  end

  test "the data is an object: JSON, or a text with a name" do
    { '{"a":1}' => { "a" => 1 }, '"two words"' => { "text" => "two words" }, '"{\"a\":1}"' => { "a" => 1 } }.each do |body, data|
      assert_equal({ "data" => data }, Transform.run(Transform.starter("agent"), Event.new(id: 1, source: sources(:github), created_at: Time.current, headers: {}, body:).envelope, "agent").payload)
    end
    [ "[1]", "1" ].each do |body|
      assert_equal "An agent takes an object of names and values. Give this one a name.", Transform.run(Transform.starter("agent"), Event.new(id: 1, source: sources(:github), created_at: Time.current, headers: {}, body:).envelope, "agent").message
    end
  end

  test "code can send data and nothing else" do
    envelope = events(:push).envelope
    run = ->(code) { Transform.run({ "mode" => "javascript", "code" => code }, envelope, "agent") }

    assert_equal({ "data" => { "ref" => "refs/heads/main" } }, run["return { data: { ref: body.ref } }"].payload)
    assert_match "Remove url", run["return { data: {}, url: 'https://example.com' }"].message
  end

  test "an event of more than 256 KB does not go, with the reason in words" do
    endpoint = start_agent_endpoint
    subscription = subscription_of(@agent, "#{endpoint.url}/")
    receive pad: "x" * 256.kilobytes
    run_due_jobs

    assert_empty endpoint.requests
    assert_equal [ "failed", "The event is larger than 256 KB, the most that an agent takes. Send less of it." ], subscription.deliveries.sole.values_at(:status, :last_error)
  end

  test "no request goes to an address that is not public, also when the name was public before" do
    subscription = subscription_of(@agent, "https://localhost/hooks")
    receive n: 1
    run_due_jobs

    delivery = subscription.deliveries.sole
    assert delivery.pending?
    assert_equal "The request to the agent failed. localhost has no public address, and postie sends the events of an agent to no other.", delivery.attempts.sole.error
  end

  test "the request goes to the address that was checked, with TLS for the name in the URL" do
    with_tls_endpoint("agent.example.com") do |port, seen|
      subscription = subscription_of(@agent, "https://agent.example.com:#{port}/hooks")
      receive n: 1
      checked = []
      at_address(->(host, _) { checked << host; "127.0.0.1" }) { run_due_jobs }

      assert subscription.deliveries.sole.delivered?, subscription.deliveries.sole.attempts.last&.error
      assert_equal [ "agent.example.com" ], checked
      assert_equal({ server_name: "agent.example.com", host: "agent.example.com:#{port}" }, seen.pop(true))
    end
  end

  test "a certificate for another name gets no event" do
    with_tls_endpoint("other.example.com") do |port, seen|
      subscription = subscription_of(@agent, "https://agent.example.com:#{port}/hooks")
      receive n: 1
      at_address(->(*) { "127.0.0.1" }) { run_due_jobs }

      assert_empty seen
      assert subscription.deliveries.sole.pending?
      assert_match "hostname mismatch", subscription.deliveries.sole.attempts.sole.error
      assert_equal "tls_error", subscription.delivery_status[:last_error]
    end
  end

  private
    def at_address(answer)
      lookup = PublicAddress.method(:of)
      PublicAddress.define_singleton_method(:of, &answer)
      yield
    ensure
      PublicAddress.define_singleton_method(:of, lookup)
    end

    # One HTTPS server on this machine, with a certificate for the name that this test trusts.
    def with_tls_endpoint(name)
      key = OpenSSL::PKey::EC.generate("prime256v1")
      certificate = OpenSSL::X509::Certificate.new.tap do |cert|
        cert.version, cert.serial, cert.public_key = 2, 1, key
        cert.subject = cert.issuer = OpenSSL::X509::Name.parse("/CN=#{name}")
        cert.not_before, cert.not_after = 1.day.ago, 1.day.from_now
        extensions = OpenSSL::X509::ExtensionFactory.new(cert, cert)
        cert.add_extension extensions.create_extension("subjectAltName", "DNS:#{name}")
        cert.add_extension extensions.create_extension("basicConstraints", "CA:TRUE", true)
        cert.sign(key, "SHA256")
      end

      seen, asked = Queue.new, nil
      context = OpenSSL::SSL::SSLContext.new.tap do |ssl|
        ssl.cert, ssl.key = certificate, key
        ssl.servername_cb = ->((_, server_name)) { asked = server_name; nil }
      end
      tcp = TCPServer.new("127.0.0.1", 0)
      server = OpenSSL::SSL::SSLServer.new(tcp, context)
      thread = Thread.new do
        loop do
          socket = server.accept
          head = socket.gets("\r\n\r\n")
          socket.read(head[/content-length: (\d+)/i, 1].to_i)
          seen << { server_name: asked, host: head[/^host: (.*)\r/i, 1] }
          socket.write "HTTP/1.1 204 No Content\r\nconnection: close\r\n\r\n"
          socket.close
        rescue OpenSSL::SSL::SSLError
          next
        end
      end

      OpenSSL::SSL::SSLContext::DEFAULT_CERT_STORE.add_cert(certificate)
      yield tcp.local_address.ip_port, seen
    ensure
      thread&.kill
      tcp&.close
    end
end
