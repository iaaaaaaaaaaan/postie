require_relative "load_test_case"

# A stranger who knows the URL of a source can fill it with large webhooks that postie refuses, and postie keeps their
# bodies. README.md asks for 2 GiB of memory, and Linux ends a postie that takes more. postie misses both promises today:
# it reads all of them for a new secret, and it shows a body with each value on a line of its own, as far in as its lists are deep.
class RefusedBodiesTest < LoadTestCase
  LIMIT = 2.gigabytes / 1.megabyte
  FORGED = { "x-hub-signature-256" => "sha256=#{"0" * 64}" }

  # A person at a browser, as far as postie can tell.
  class Browser
    def initialize(url)
      @url, @cookies = URI(url), {}
    end

    def get(path) = ask(Net::HTTP::Get.new(path))
    def post(path, **fields) = ask(Net::HTTP::Post.new(path).tap { it.form_data = { authenticity_token: @token, **fields } })

    private
      def ask(request)
        request["cookie"] = @cookies.map { it.join("=") }.join("; ")
        answer = Net::HTTP.start(@url.host, @url.port, read_timeout: 300) { it.request(request) }
        answer.get_fields("set-cookie")&.each { @cookies.store(*it.split(";").first.split("=", 2)) }
        @token = answer.body[/name="csrf-token" content="([^"]+)"/, 1] || @token
        answer.code
      end
  end

  setup do
    start_postie
    @url = @postie.ask(<<~RUBY)
      source = Source.create!(name: "GitHub", kind: "github", signature_check: "github")
      puts Rails.application.routes.url_helpers.hook_url(source.token)
    RUBY
    @browser = Browser.new(@postie.url)
    @browser.get "/session/new"
    @browser.post "/session", email_address: RunningPostie::OWNER_EMAIL, password: RunningPostie::OWNER_PASSWORD
  end

  test "a person makes a new secret after 24 refused webhooks of 25 MiB, and postie stays under 2 GiB" do
    refuse pushes(24, bytes: Webhook::MAX_BODY_SIZE)

    assert_under_limit("A new secret") { assert_equal "303", @browser.post("/sources/1/signing_secret", keep: "day") }
  end

  test "a person opens a refused webhook of 6 MiB, all of it 90 lists deep, and postie stays under 2 GiB" do
    refuse [ "#{"[" * 90}#{"1," * 3.megabytes}1#{"]" * 90}" ] # postie reads lists up to 90 deep.

    assert_under_limit("Opening it") { assert_equal "200", @browser.get("/sources/1/refused_requests/1") }
  end

  private
    def refuse(bodies)
      assert_under_limit("#{bodies.size} refused") { assert_equal [ 401 ], send_webhooks(@url, bodies, per_second: 1, **FORGED).map(&:status).uniq }
    end

    def assert_under_limit(what)
      most, started_at = @postie.memory, now
      watch = Thread.new { loop { most = [ most, @postie.memory ].max; sleep 0.1 } }
      yield
      say what, "#{most} MiB at most", "#{(now - started_at).round(1)} s"
      assert_operator most, :<, LIMIT
    ensure
      watch.kill
    end
end
