require "test_helper"

class Sources::SignatureChecksControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:one)
    @source = sources(:github)
  end

  test "update takes only a check that postie knows, and no secret" do
    patch source_signature_check_path(@source), params: { source: { signature_check: "uptime" } }
    assert_response :unprocessable_content
    assert_nil @source.reload.signature_check

    patch source_signature_check_path(@source), params: { source: { signature_check: "github", signing_secret: "a chosen secret" } }
    assert_not_equal "a chosen secret", @source.reload.signing_secret
  end
end
