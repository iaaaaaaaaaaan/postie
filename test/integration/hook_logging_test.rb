require "test_helper"

class HookLoggingTest < ActionDispatch::IntegrationTest
  setup { @token = sources(:github).token }

  test "the log has no signing secret, and nothing of a refused request" do
    source = sources(:github)
    sign_in_as users(:one)

    log = capture_log do
      patch source_signature_check_path(source), params: { source: { signature_check: "stripe" } }
      patch source_signing_secret_path(source), params: { source: { signing_secret: "whsec_private" } }
      post hook_path(@token, a: "a-private-query"), params: { note: "a private note" }.to_json, headers: { "Stripe-Signature" => "t=1,v1=a-private-signature" }
      assert_response :unauthorized
      get source_refused_request_path(source, source.refused_requests.sole)
      assert_select "code", /a private note/

      patch source_signature_check_path(source), params: { source: { signature_check: "" } }
      post source_admission_path(source)
      assert_equal "Let 1 request in, oldest first.", flash[:notice]
    end

    assert_match source_admission_path(source), log
    assert_no_match(/whsec_private|a private note|a-private-signature|a-private-query/, log)
  end

  test "the log has nothing that a check of the URL brings, and not where postie confirms a subscription" do
    source = sources(:github)

    log = capture_log do
      source.update!(kind: "meta")
      get hook_path(@token, "hub.mode": "subscribe", "hub.challenge": "a-private-challenge", "hub.verify_token": source.verify_token)
      assert_response :ok

      source.update!(kind: "asana")
      post hook_path(@token), params: +"", headers: { "X-Hook-Secret" => "a-private-secret" }
      assert_response :ok

      source.update!(kind: "sns")
      body = { TopicArn: "arn:aws:sns:us-west-2:123456789012:deploys", Token: "a-private-token" }.to_json
      post hook_path(@token), params: body, headers: { "X-Amz-Sns-Message-Type" => "SubscriptionConfirmation" }
      assert_response :ok
    end

    assert_equal 3, source.url_checks.count
    assert_match "UPDATE", log
    assert_no_match(/a-private|#{source.verify_token}|#{@token}/, log)
  end

  test "the log has no token and no payload" do
    log = capture_log do
      post hook_path(@token), params: { note: "a private note" }.to_json, headers: { "CONTENT_TYPE" => "application/json" }
      assert_response :accepted

      post "http://www.example.com//hooks/#{@token}", params: { note: "a private note" }.to_json
      assert_response :accepted

      post hook_path(@token), params: { note: "a private note" }
      assert_response :accepted

      post hook_path(@token), params: +"{a private note"
      assert_response :bad_request

      get hook_path(@token)
      assert_response :method_not_allowed

      get new_session_path
    end

    assert_match new_session_path, log
    assert_no_match @token, log
    assert_no_match "private note", log
  end
end
