require "test_helper"
require "test_helpers/tracker_test_helper"

# Issues, queues and buckets from their form to a delivered event, and nothing on the way that keeps their secrets.
class RecordLoggingTest < ActionDispatch::IntegrationTest
  include TrackerTestHelper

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
      assert_redirected_to destinations_path
      destination = Destination.find_by!(name: "team")
      log << capture_log { get edit_destination_path(destination) }
      assert_not_includes response.body, secret
      Connection.create!(source: sources(:github), destination:, transform: { "mode" => "javascript", "code" => "return { body: 'a private note' }" })

      log << capture_log do
        post hook_path(sources(:github).token), params: +"{}"
        perform_enqueued_jobs
        @refuse = ->(request) { [ 403, {}, [ echo[request].to_json ] ] }
        post hook_path(sources(:github).token), params: +"{}"
        perform_enqueued_jobs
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

  test "an address that is saved and cannot be read fails in words, and stays out of the log" do
    sign_in_as users(:one)

    {
      Destination::GithubIssues => { repository: "acme/sec|ret", token: GITHUB_TOKEN },
      Destination::Sqs => { queue_url: "https://sqs.us-east-1.amazonaws.com/sec|ret", **KEY },
      Destination::S3 => { bucket_url: "https://storage.example.com/sec|ret", region: "", **KEY }
    }.each do |kind, setup|
      destination = kind.new(name: "team", **setup).tap { it.save!(validate: false) }
      connection = Connection.create!(source: sources(:github), destination:, transform: { "mode" => "javascript", "code" => "return { body: 'a' }" })

      log = capture_log do
        post hook_path(sources(:github).token), params: +"{}"
        perform_enqueued_jobs
      end

      assert_equal [ "failed", "postie cannot read the URL of team. Edit this destination and paste the URL again." ],
        Delivery.find_by!(connection:).then { [ it.status, it.last_error ] }, kind
      assert_match "DeliveryJob", log
      assert_no_match(/sec\|ret/, log, kind)
      connection.destroy!
    end
  end
end
