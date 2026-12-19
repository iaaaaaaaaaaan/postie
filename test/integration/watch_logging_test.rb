require "test_helper"
require "test_helpers/endpoint_test_helper"

class WatchLoggingTest < ActionDispatch::IntegrationTest
  include EndpointTestHelper

  test "the log has no credential, no URL of a watch, and nothing that came from there" do
    sign_in_as users(:one)
    answers = [ '[{"id":"private-1","note":"a private note"}]', '[{"id":"private-2","note":"a private note"}]' ]
    site = start_endpoint { |request| request.path.end_with?("gone") ? [ 404, {}, [ "a private answer" ] ] : [ 200, {}, [ answers.first ] ] }
    url = "#{site.url}/private-path?key=private-key"

    log = capture_log do
      attributes = { name: "Releases", url:, every: "15", sign_in: "bearer", token: "private-token" }
      post watches_preview_path, params: { watch: attributes }
      assert_response :ok
      post watches_path, params: { watch: attributes }
      watch = Watch.sole

      answers.shift
      watch.update!(next_look_at: 1.minute.ago)
      WatchJob.perform_now(watch.id)
      assert_equal 1, watch.source.events.count

      patch watch_preview_path(watch), params: { watch: attributes.merge(sign_in: "header", header_name: "x-api-key", header_value: "private-value") }
      patch watch_path(watch), params: { watch: attributes.merge(url: "#{url}/gone", sign_in: "basic", user: "private-user", password: "private-password") }
      assert_predicate watch.reload, :failing?
    end

    assert_match "watches", log
    assert_no_match(/private/, log)
  end
end
