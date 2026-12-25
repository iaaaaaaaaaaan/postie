require "test_helper"
require "test_helpers/endpoint_test_helper"
require "test_helpers/queue_test_helper"

# Each kind from its form to a delivered message, and nothing on the way that keeps its secrets.
class ChatLoggingTest < ActionDispatch::IntegrationTest
  include EndpointTestHelper
  include QueueTestHelper

  TOKEN = "123456789:AAsecretsecretsecretsecretsecretsecret"

  setup { @endpoint = start_endpoint { |request| [ 200, {}, [ { ok: true, said: "#{request.path} #{request.headers["authorization"]}" }.to_json ] ] } }

  {
    "discord" => { webhook_url: "/api/webhooks/1/secret" },
    "teams" => { webhook_url: "/workflows/secret?sig=secret%2Bsig" },
    "google_chat" => { webhook_url: "/v1/spaces/A/messages?key=secretkey&token=secret%2Btoken" },
    "telegram" => { bot_token: TOKEN, chat_id: "-1001234567890" },
    "matrix" => { homeserver: "", room_id: "!abc:example.org", access_token: "secret_token" },
    "mattermost" => { webhook_url: "/hooks/secret" }
  }.each do |kind, setup|
    test "#{kind} delivers, and neither the log nor the attempt has its secret" do
      sign_in_as users(:one)
      setup = setup.to_h { |name, value| [ name, name.in?(%i[ webhook_url homeserver ]) ? "#{@endpoint.url}#{value}" : value ] }

      log = capture_log { post destinations_path, params: { kind:, destination: { name: "team", **setup } } }
      assert_redirected_to new_connection_path(destination_id: Destination.find_by!(name: "team"))
      Connection.create!(source: sources(:github), destination: Destination.find_by!(name: "team"), transform: sending("a private note"))
      log += capture_log do
        post hook_path(sources(:github).token), params: +"{}"
        stub_const(Destination::Telegram, :API, @endpoint.url) { run_due_jobs }
      end

      assert_match(/secret/, @endpoint.requests.pop(true).then { "#{it.path} #{it.headers}" })
      attempt = Attempt.sole
      assert_equal "delivered", attempt.delivery.status
      assert_no_match(/secret/, attempt.attributes.to_json)
      assert_match "INSERT INTO \"attempts\"", log
      assert_no_match(/(?<!_)secret|private/, log)
    end
  end

  test "a URL that is saved and cannot be read fails in words, and stays out of the log" do
    sign_in_as users(:one)

    [ Destination::Slack, Destination::Discord, Destination::Teams, Destination::GoogleChat, Destination::Mattermost ].each do |kind|
      destination = kind.new(name: "team", webhook_url: "https://chat.example.com/secret|secret?key=secret").tap { it.save!(validate: false) }
      connection = Connection.create!(source: sources(:github), destination:, transform: sending("Hello"))
      words = "postie cannot read the URL of team. Edit this destination and paste the URL again."

      log = capture_log do
        post destination_test_path(destination), params: { transform: sending("Hello"), event_id: events(:push).id }
        assert_equal [ 200, "error", words ], [ response.status, *response.parsed_body.values_at("status", "text") ], kind
        post hook_path(sources(:github).token), params: +"{}"
        run_due_jobs
      end

      assert_equal [ "failed", words ], Delivery.find_by!(connection:).then { [ it.status, it.last_error ] }, kind
      assert_match "DeliveryJob", log
      assert_no_match(/secret/, log, kind)
      connection.destroy!
    end
  end

  test "a mail is delivered, and neither its text nor its address is in the log" do
    sign_in_as users(:one)

    log = capture_log { post destinations_path, params: { kind: "mail", destination: { name: "team", address: "private-channel@example.com" } } }
    assert_redirected_to new_connection_path(destination_id: Destination.find_by!(name: "team"))
    Connection.create!(source: sources(:github), destination: Destination.find_by!(name: "team"), transform: sending("a private note"))
    post hook_path(sources(:github).token), params: +"{}"

    log << capture_log { assert_emails(1) { perform_enqueued_jobs } }

    assert_equal "delivered", Delivery.sole.status
    assert_equal [ "a private note", "a private note" ], ActionMailer::Base.deliveries.last.then { [ it.subject, it.body.decoded ] }
    assert_no_match(/private/, log)
  end

  test "without mail the delivery says why, and is not tried again" do
    destination = Destination::Mail.create!(name: "team", address: "team@example.com")
    Connection.create!(source: sources(:github), destination:, transform: sending("Hello"))
    post hook_path(sources(:github).token), params: +"{}"

    without_mail { assert_no_emails { perform_enqueued_jobs } }

    assert_equal [ "failed", Destination::Mail::OFF ], Delivery.sole.then { [ it.status, it.last_error ] }
  end
end
