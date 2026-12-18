require "test_helper"

class Sources::SigningSecretsControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:one)
    @source = sources(:github)
    @source.update!(signature_check: "stripe")
  end

  test "update keeps the secret of the sender" do
    patch source_signing_secret_path(@source), params: { source: { signing_secret: "whsec_test" } }

    assert_redirected_to source_path(@source)
    assert_equal "Saved the secret.", flash[:notice]
    assert_equal "whsec_test", @source.reload.signing_secret
  end

  test "update without a secret" do
    patch source_signing_secret_path(@source), params: { source: { signing_secret: " " } }

    assert_redirected_to source_path(@source)
    assert_equal "Paste the secret first.", flash[:alert]
  end
end
