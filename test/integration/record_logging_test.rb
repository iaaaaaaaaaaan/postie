require "test_helper"
require "test_helpers/tracker_test_helper"
require "test_helpers/queue_test_helper"

# Issues, queues and buckets from their form to a delivered event, and nothing on the way that keeps their secrets.
class RecordLoggingTest < ActionDispatch::IntegrationTest
  include TrackerTestHelper
  include QueueTestHelper

  KEY = { access_key_id: "AKIAIOSFODNN7EXAMPLE", secret_access_key: "secret/Access+key" }

  # Each with an ordinary word that is near its secret in the request, and that stays in the attempt.
  {
    "github_issues" => [ { repository: "acme/billing", token: GITHUB_TOKEN }, "application/vnd.github+json" ],
    "linear" => [ { team: "ENG", api_key: LINEAR_KEY }, "application/json" ],
    "sqs" => [ { queue_url: "/123456789012/orders.fifo", **KEY }, "us-east-1/sqs/aws4_request" ],
    "s3" => [ { bucket_url: "/events", region: "", **KEY }, "us-east-1/s3/aws4_request" ]
  }.each do |kind, (setup, word)|
    test "#{kind} delivers, and neither the log nor the attempts have its secret, also when it is refused" do
      sign_in_as users(:one)
      setup = setup.to_h { |name, value| [ name, name.end_with?("url") ? "#{@tracker.url}#{value}" : value ] }
      secret = setup.values.last
      echo = ->(request) { { said: "#{request.headers["authorization"]} #{secret} #{secret.to_json} #{CGI.escape(secret)}" } }
      @refuse = ->(request) { [ 200, {}, [ echo[request].to_json ] ] } unless kind.in?(%w[ github_issues linear ])

      log = capture_log { post destinations_path, params: { kind:, destination: { name: "team", **setup } } }
      destination = Destination.find_by!(name: "team")
      assert_redirected_to new_connection_path(destination_id: destination)
      log << capture_log { get edit_destination_path(destination) }
      assert_not_includes response.body, secret
      Connection.create!(source: sources(:github), destination:, transform: { "mode" => "javascript", "code" => "return { body: 'a private note' }" })

      log << capture_log do
        post hook_path(sources(:github).token), params: +"{}"
        run_jobs_for 2.seconds
        @refuse = ->(request) { [ 403, {}, [ echo[request].to_json ] ] }
        post hook_path(sources(:github).token), params: +"{}"
        run_jobs_for 2.seconds
      end

      assert_equal %w[ delivered failed ], Delivery.order(:id).pluck(:status)
      assert_includes requests_to_tracker.first.headers["authorization"], kind.in?(%w[ github_issues linear ]) ? secret : "Signature="
      kept = Attempt.all.map { it.attributes.to_json }.join
      assert_no_match(/secret|Signature=\h/, kept)
      assert_includes kept, word
      assert_match "INSERT INTO \"attempts\"", log
      assert_no_match(/secret[^_]|private|Signature=\h/, log)
      assert_no_match(/secret/, ActiveRecord::Base.connection.select_values("SELECT config FROM destinations").join)
    end
  end

  # As a row can be that no form has seen.
  test "a setup that is saved and cannot work fails in words, and stays out of the log and of the page" do
    sign_in_as users(:one)
    unreadable = "postie cannot read the URL of team. Edit this destination and paste the URL again."
    missing = ->(label) { "team has no #{label}. Edit this destination and fill it in." }
    sqs, s3 = "https://sqs.us-east-1.amazonaws.com/123456789012/orders", "https://storage.example.com/events"

    [
      [ Destination::GithubIssues, { repository: "acme/sec|ret", token: GITHUB_TOKEN }, unreadable ],
      [ Destination::GithubIssues, { token: GITHUB_TOKEN }, missing["Repository"] ],
      [ Destination::GithubIssues, { repository: "acme/billing" }, missing["GitHub token"] ],
      [ Destination::Linear, { team: "ENG" }, missing["API key"] ],
      [ Destination::Linear, { api_key: LINEAR_KEY }, missing["Team key"] ],
      [ Destination::Sqs, { queue_url: "https://sqs.us-east-1.amazonaws.com/sec|ret", **KEY }, unreadable ],
      [ Destination::Sqs, { queue_url: "orders", **KEY }, unreadable ],
      [ Destination::Sqs, { **KEY }, unreadable ],
      [ Destination::Sqs, { queue_url: sqs, secret_access_key: "a" }, missing["Access key ID"] ],
      [ Destination::S3, { bucket_url: "https://storage.example.com/sec|ret", region: "", **KEY }, unreadable ],
      [ Destination::S3, { bucket_url: "acme-events", **KEY }, unreadable ],
      [ Destination::S3, { bucket_url: "https://ops:sec|ret@storage.example.com/events".tr("|", "-"), **KEY }, unreadable ],
      [ Destination::S3, { **KEY }, missing["Bucket URL"] ],
      [ Destination::S3, { bucket_url: s3, access_key_id: "AKIAIOSFODNN7EXAMPLE" }, missing["Secret access key"] ]
    ].each do |kind, setup, words|
      destination = kind.new(name: "team", **setup).tap { it.save!(validate: false) }
      transform = { "mode" => "javascript", "code" => "return { body: 'a' }" }
      connection = Connection.create!(source: sources(:github), destination:, transform:)

      log = capture_log do
        post hook_path(sources(:github).token), params: +"{}"
        run_jobs_for 2.seconds
        post destination_test_path(destination), params: { event_id: Event.last.id, transform: transform.to_json }
      end

      delivery = Delivery.find_by!(connection:)
      assert_equal [ "failed", words, 0 ], [ delivery.status, delivery.last_error, delivery.attempts.count ], setup
      assert_includes response.parsed_body.to_json, words
      assert_match "DeliveryJob", log
      assert_no_match(/sec.ret/, log, kind)
      connection.destroy!
    end
  end
end
