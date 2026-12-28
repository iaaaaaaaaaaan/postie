require "test_helper"

class Sources::SignatureChecksControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:one)
    @source = sources(:github)
  end

  test "update takes only a check that postie knows, and no secret" do
    patch source_signature_check_path(@source), params: { source: { signature_check: "sns" } }
    assert_response :unprocessable_content
    assert_nil @source.reload.signature_check

    patch source_signature_check_path(@source), params: { source: { signature_check: "github", signing_secret: "a chosen secret" } }
    assert_not_equal "a chosen secret", @source.reload.signing_secret
  end

  test "update leaves the check of a source whose sender signs with a certificate" do
    @source.update!(kind: "sns")

    [ "github", "generic" ].each do |check|
      patch source_signature_check_path(@source), params: { source: { signature_check: check } }

      assert_response :unprocessable_content
      assert_nil @source.reload.signature_check
    end
  end

  test "a source from before that checks something else than its sender signs can be renamed, and put right" do
    @source.update_columns(kind: "sns", signature_check: "generic", signing_secret: "whsec_a")

    assert @source.reload.update(name: "Alarms")
    get source_path(@source)
    assert_select "form[action=?]", source_signature_check_path(@source)

    patch source_signature_check_path(@source), params: { source: { signature_check: "" } }
    assert_predicate @source.reload, :checks_certificate?
  end
end
