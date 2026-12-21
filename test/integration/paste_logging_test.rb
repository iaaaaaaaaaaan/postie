require "test_helper"

class PasteLoggingTest < ActionDispatch::IntegrationTest
  TURBO = { "Accept" => "text/vnd.turbo-stream.html, text/html" }

  test "the log has nothing of a paste, as it has nothing of the webhook: not when postie makes an event of it, or refuses it" do
    source = sources(:github)
    sign_in_as users(:one)
    command = "curl '#{hook_url(source.token)}' -u ada:a-private-password -H 'Authorization: Bearer a-private-bearer' -H 'Cookie: sid=a-private-cookie'"

    log = capture_log do
      assert_difference -> { source.events.count }, 2 do
        post source_pastes_path(source), params: { paste: { text: %(#{command} --json '{"note": "a private note"}') } }
        post source_pastes_path(source), params: { paste: { text: "#{command} -d 'note=a private note'" } }
      end

      post source_pastes_path(source), params: { paste: { text: "#{command} -X PUT -d 'note=a private note'" } }, headers: TURBO
      assert_response :unprocessable_content
      post source_pastes_path(source), params: { paste: { text: "a private note" } }
      assert_equal "postie made no event of what you pasted. That is neither JSON nor a curl command.", flash[:alert]
    end

    assert_match source_pastes_path(source), log
    assert_no_match(/a-private|private note|#{source.token}/, log)
  end
end
