require "test_helper"

class Sources::PastesControllerTest < ActionDispatch::IntegrationTest
  TURBO = { "Accept" => "text/vnd.turbo-stream.html, text/html" }

  setup do
    sign_in_as users(:one)
    Event.delete_all
    @source = sources(:github)
  end

  test "create makes an event of a pasted command, as of the webhook that it sends, and it says what sends" do
    @source.update_columns(kind: nil, name: Source::FIRST_NAME)

    post source_pastes_path(@source), params: { paste: { text: <<~CURL } }, headers: { "Referer" => "http://#{host}#{root_path}" }
      curl -X POST '#{hook_url(@source.token)}' \\
        -H 'X-GitHub-Event: push' \\
        -H 'Content-Type: application/json' \\
        -d '{"ref": "refs/heads/main", "pusher": {"name": "ada"}}'
    CURL

    event = Event.sole
    assert_redirected_to root_path
    assert_equal "postie made event #{event.id} of what you pasted.", flash[:notice]
    assert_equal [ "github", "GitHub" ], [ @source.reload.kind, @source.name ]
    assert_equal [ "refs/heads/main", "push", users(:one) ], [ event.payload["ref"], event.headers["x-github-event"], event.pasted_by ]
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

  test "create signs a paste for a source that checks signatures, unless it brings a signature of its own" do
    @source.update!(signature_check: "github")

    post source_pastes_path(@source), params: { paste: { text: %({"zen": "Keep it simple."}) } }
    assert_equal "Keep it simple.", Event.sole.payload["zen"]

    post source_pastes_path(@source), params: { paste: { text: %(curl #{hook_url(@source.token)} -H 'X-Hub-Signature-256: sha256=0000' --json '{"zen": "Forged."}') } }, headers: TURBO
    assert_response :unprocessable_content
    assert_select "turbo-stream[action=update][target=?] #paste_text_error", "paste_source_#{@source.id}", "The signature did not match."
    assert_equal 1, Event.count
    assert_empty @source.refused_requests
  end

  test "create says why there is no event, and keeps nothing" do
    {
      " \n " => "Paste a JSON body or a curl command first.",
      "Deploy is done" => "That is neither JSON nor a curl command.",
      %(curl -X GET #{hook_url(@source.token)} --data-raw '{}') => "Send the webhook with POST.",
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

  test "create answers no check of the URL with a paste" do
    @source.update!(kind: "asana")

    post source_pastes_path(@source), params: { paste: { text: %(curl #{hook_url(@source.token)} -H 'X-Hook-Secret: abc' -d '{}') } }, headers: TURBO

    assert_select "#paste_text_error", "That is Asana's check of the URL. postie answers it when Asana sends it, and makes no event of it."
    assert_nil @source.reload.signature_check
    assert_empty @source.url_checks
  end

  test "create answers 400 to a paste with no one value under paste[text], or with a paste in the URL" do
    [ { paste: "{}" }, { paste: "" }, { paste: [ "{}" ] }, { paste: { text: [ "{}" ] } }, { paste: { other: "{}" } } ].each do |params|
      post source_pastes_path(@source), params:, headers: TURBO
      assert_response :bad_request, params.inspect
    end

    [ source_pastes_path(@source, paste: { text: "{}" }), "#{source_pastes_path(@source)}?%70aste%5Btext%5D=%7B%7D" ].each do |url|
      post url, params: { paste: { text: "{}" } }, headers: TURBO
      assert_response :bad_request, url
    end
    assert_empty Event.all
  end

  test "create answers 422 to a file or a bare name under paste[text], as to a paste that is no JSON body or curl command" do
    post source_pastes_path(@source), params: { paste: { text: Rack::Test::UploadedFile.new(StringIO.new("{}"), "application/json", original_filename: "body.json") } }, headers: TURBO
    assert_response :unprocessable_content
    assert_select "#paste_text_error", "That is neither JSON nor a curl command."

    post source_pastes_path(@source), params: "paste[text]", headers: TURBO.merge("Content-Type" => "application/x-www-form-urlencoded")
    assert_response :unprocessable_content
    assert_select "#paste_text_error", "Paste a JSON body or a curl command first."
    assert_empty Event.all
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

  test "create says why without Turbo too" do
    post source_pastes_path(@source), params: { paste: { text: "Deploy is done" } }, headers: { "Referer" => "http://#{host}#{root_path}" }

    assert_redirected_to root_path
    assert_equal "postie made no event of what you pasted. That is neither JSON nor a curl command.", flash[:alert]
  end
end
