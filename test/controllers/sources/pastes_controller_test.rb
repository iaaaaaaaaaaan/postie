require "test_helper"

class Sources::PastesControllerTest < ActionDispatch::IntegrationTest
  TURBO = { "Accept" => "text/vnd.turbo-stream.html, text/html" }

  setup do
    sign_in_as users(:one)
    Event.delete_all
    @source = sources(:github)
  end

  test "create makes an event of a pasted body, as of a webhook with it, and leaves it to the first webhook to say what sends" do
    @source.update_columns(kind: nil, name: Source::FIRST_NAME)

    post source_pastes_path(@source), params: { paste: { text: %({"ref": "refs/heads/main", "pusher": {"name": "ada"}}) } }, headers: { "Referer" => "http://#{host}#{root_path}" }

    event = Event.sole
    assert_redirected_to root_path
    assert_equal "postie made event #{event.id} of what you pasted.", flash[:notice]
    assert_equal [ nil, Source::FIRST_NAME ], [ @source.reload.kind, @source.name ]
    assert_equal [ "refs/heads/main", users(:one) ], [ event.payload["ref"], event.pasted_by ]
    assert_nil event.answered_at, "No sender waited for an answer."

    get event_path(event)
    assert_select "p", /POST, no query\. Pasted by one@example\.com, and stored at/
  end

  test "an event that a person pasted names them apart from the owner, also with a name like the owner's address" do
    users(:two).update!(full_name: "one@example.com")
    sign_in_as users(:two)

    post source_pastes_path(@source), params: { paste: { text: %({"zen": "Keep it simple."}) } }

    get event_path(Event.sole)
    assert_select "p", /Pasted by one@example\.com \(two@example\.com\), and stored at/
  end

  test "create signs a paste for a source that checks signatures" do
    @source.update!(signature_check: "github")

    post source_pastes_path(@source), params: { paste: { text: %({"zen": "Keep it simple."}) } }

    assert_equal "Keep it simple.", Event.sole.payload["zen"]
    assert Source::GithubSignature.signed?(Webhook.new(headers: Event.sole.headers, body: Event.sole.body), @source.signing_secret)
  end

  test "create says why there is no event, and keeps nothing" do
    {
      " \n " => "Paste a JSON body first.",
      "Deploy is done" => "That is not JSON.",
      %({"a": 1,}) => "That is not JSON: expected object key, got: '}' at line 1 column 9."
    }.each do |text, reason|
      post source_pastes_path(@source), params: { paste: { text: } }, headers: TURBO

      assert_response :unprocessable_content
      assert_select "turbo-stream[action=update][target=?]", "paste_source_#{@source.id}" do
        assert_select "#paste_text_error", reason
        assert_select "textarea[aria-invalid=true]", text
      end
    end
    assert_empty Event.all
    assert_empty RefusedRequest.all
    assert_equal "github", @source.reload.kind
  end

  test "create says that the source is gone, when another tab deleted it" do
    @source.destroy!

    post source_pastes_path(@source), params: { paste: { text: %({"zen": "Keep it simple."}) } }, headers: TURBO

    assert_redirected_to changes_path(at: "source:#{@source.id}")
    follow_redirect!
    assert_select ".alert", "This source is deleted."
    assert_empty Event.all

    post source_pastes_path(0), params: { paste: { text: "{}" } }
    assert_response :not_found
  end
end
