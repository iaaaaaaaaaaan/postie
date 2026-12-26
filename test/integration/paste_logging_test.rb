require "test_helper"

class PasteLoggingTest < ActionDispatch::IntegrationTest
  TURBO = { "Accept" => "text/vnd.turbo-stream.html, text/html" }

  test "the log has nothing of a paste, as it has nothing of the webhook: not when postie makes an event of it, or refuses it" do
    source = sources(:github)
    sign_in_as users(:one)

    log = capture_log do
      assert_difference -> { source.events.count } do
        post source_pastes_path(source), params: { paste: { text: %({"note": "a private note"}) } }
      end

      post source_pastes_path(source), params: { paste: { text: %({"note": a private note}) } }, headers: TURBO
      assert_response :unprocessable_content
      post source_pastes_path(source), params: { paste: { text: "a private note" } }
      assert_equal "postie made no event of what you pasted. That is not JSON.", flash[:alert]
    end

    assert_match source_pastes_path(source), log
    assert_no_match(/private note|#{source.token}/, log)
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

  test "a paste leaves no more than its event: nothing in a job, the change log or the refused requests" do
    source = sources(:github)
    Connection.create!(source:, destination: destinations(:deploys), transform: sending("Hello"))
    sign_in_as users(:one)

    post source_pastes_path(source), params: { paste: { text: %({"note": "a private note"}) } }
    post source_pastes_path(source), params: { paste: { text: "a private note" } }

    assert_equal 1, enqueued_jobs.size
    assert_no_match(/private note|#{source.token}/, [ enqueued_jobs, Change.all.map(&:aspects) ].inspect)
    assert_empty RefusedRequest.all
  end
end
