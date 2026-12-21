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
      post source_pastes_path(source), params: { paste: { text: "#{command} -H $'X-Note: a\\x00b' --json '{}'" } }, headers: TURBO
      assert_response :unprocessable_content
      post source_pastes_path(source), params: { paste: { text: "a private note" } }
      assert_equal "postie made no event of what you pasted. That is neither JSON nor a curl command.", flash[:alert]
    end

    assert_match source_pastes_path(source), log
    assert_no_match(/a-private|private note|#{source.token}/, log)
  end

  test "the log has nothing of a paste in a shape that the form never sends, and filters one in the URL by its name" do
    source = sources(:github)
    path = source_pastes_path(source)
    sign_in_as users(:one)

    log = capture_log do
      [ { paste: "a-private-note" }, { paste: [ "a-private-note" ] }, { paste: { text: [ "a-private-note" ] } }, { paste: { other: "a-private-note" } } ].each do |params|
        post path, params:, headers: TURBO
        assert_response :bad_request, params.inspect
      end

      [ "paste[text]=a-private-note", "paste%5Btext%5D=a-private-note", "paste%5btext%5d=a-private-note", "paste[]=a-private-note", "paste=a-private-note" ].each do |query|
        post "#{path}?#{query}", params: { paste: { text: "{}" } }, headers: TURBO
        assert_response :bad_request, query
      end
    end

    assert_match %(Started POST "#{path}?paste[text]=[FILTERED]"), log
    assert_match %(Started POST "#{path}?paste%5Btext%5D=[FILTERED]"), log
    assert_no_match "private-note", log
  end

  test "the log has each fault of a paste, as of any other request" do
    source = sources(:github)
    sign_in_as users(:one)

    log = capture_log do
      post source_pastes_path(source), params: { note: "{}" }, headers: TURBO
      assert_response :bad_request
      post source_pastes_path(source), params: { paste: { text: "a note" } }, headers: { "Accept" => "application/json" }
      assert_response :not_acceptable
      post source_pastes_path(source_id: 0), params: { paste: { text: "{}" } }, headers: TURBO
      assert_response :not_found
      with_forgery_protection do
        post source_pastes_path(source), params: { paste: { text: "{}" } }, headers: TURBO.merge("Origin" => "https://other.example")
        assert_response :unprocessable_content
      end
    end

    assert_match "ActionController::ParameterMissing (param is missing or the value is empty or invalid: paste)", log
    assert_match "ActionController::UnknownFormat", log
    assert_match %(ActiveRecord::RecordNotFound (Couldn't find Source with 'id'="0")), log
    assert_match "ActionController::InvalidAuthenticityToken (HTTP Origin header (https://other.example) didn't match", log
  end

  test "a paste leaves no more than its event: nothing in a job, the change log or the refused requests" do
    source = sources(:github).tap { it.update_columns(kind: nil) }
    Connection.create!(source:, destination: destinations(:deploys), transform: sending("Hello"))
    sign_in_as users(:one)

    post source_pastes_path(source), params: { paste: { text: %(curl '#{hook_url(source.token)}' -u ada:a-private-password -H 'X-GitHub-Event: push' --json '{"note": "a private note"}') } }
    post source_pastes_path(source), params: { paste: { text: "curl -X PUT '#{hook_url(source.token)}' -d 'note=a private note'" } }

    assert_equal [ "github", 1 ], [ source.reload.kind, enqueued_jobs.size ]
    assert_no_match(/a-private|private note|#{source.token}/, [ enqueued_jobs, Change.all.map(&:aspects) ].inspect)
    assert_empty RefusedRequest.all
  end
end
