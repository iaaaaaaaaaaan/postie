require "test_helper"

class HookLoggingTest < ActionDispatch::IntegrationTest
  setup { @token = sources(:github).token }

  test "the log has no token and no payload" do
    log = capture_log do
      post hook_path(@token), params: { note: "a private note" }.to_json, headers: { "CONTENT_TYPE" => "application/json" }
      assert_response :accepted

      post "http://www.example.com//hooks/#{@token}", params: { note: "a private note" }.to_json
      assert_response :accepted

      post hook_path(@token), params: +"a private note"
      assert_response :bad_request

      get hook_path(@token)
      assert_response :method_not_allowed

      get new_session_path
    end

    assert_match new_session_path, log
    assert_no_match @token, log
    assert_no_match "private note", log
  end

  private
    def capture_log
      log = StringIO.new
      logger = ActiveSupport::Logger.new(log)
      Rails.logger.broadcast_to(logger)
      yield
      log.string
    ensure
      Rails.logger.stop_broadcasting_to(logger)
    end
end
