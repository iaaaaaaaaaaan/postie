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

      get changes_path
    end

    assert_match %(Started GET "#{changes_path}"), log
    assert_no_match(/a-private|private note|#{source.token}/, log)
  end

  test "the log has nothing of a paste in a shape that the form never sends" do
    source = sources(:github)
    sign_in_as users(:one)

    log = capture_log do
      [ { paste: "a-private-note" }, { paste: [ "a-private-note" ] }, { paste: { text: [ "a-private-note" ] } }, { paste: { other: "a-private-note" } } ].each do |params|
        post source_pastes_path(source), params:, headers: TURBO
        assert_response :bad_request, params.inspect
      end

      [ "paste[text]=a-private-note%zz", "paste[text]=a-private-note%FF" ].each do |body|
        post source_pastes_path(source), params: body, headers: TURBO.merge("Content-Type" => "application/x-www-form-urlencoded")
        assert_response :bad_request, body
      end

      path = source_pastes_path(source)
      [ "#{path}?paste[text]=a-private-note%FF", "#{path}?paste[text]=a-private-note", "#{path}?paste%5Btext%5D=a-private-note", "#{path}?%70aste%5Btext%5D=a-private-note", "#{path}?paste=a-private-note", "/#{path}/?paste=a-private-note" ].each do |url|
        post url, params: { paste: { text: "{}" } }, headers: TURBO
        assert_response :bad_request, url
      end

      get changes_path
    end

    assert_match %(Started GET "#{changes_path}"), log
    assert_no_match "private-note", log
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
