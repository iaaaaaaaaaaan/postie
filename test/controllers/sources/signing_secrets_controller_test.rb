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

  test "update keeps the old secret working for a time" do
    @source.paste_signing_secret("whsec_old")

    patch source_signing_secret_path(@source), params: { source: { signing_secret: "whsec_new" } }
    assert_response :bad_request

    patch source_signing_secret_path(@source), params: { source: { signing_secret: "whsec_new" }, keep: "day" }
    assert_equal "Saved the secret. The old one works for 1 day more.", flash[:notice]
    assert_equal [ "whsec_new", "whsec_old" ], [ @source.reload.signing_secret, @source.retired_credentials.sole.signing_secret ]
  end

  test "update with the secret that postie has replaces nothing" do
    @source.paste_signing_secret("whsec_test")

    %w[ day none ].each do |keep|
      patch source_signing_secret_path(@source), params: { source: { signing_secret: " whsec_test\n" }, keep: }

      assert_equal "postie has this secret already.", flash[:notice]
    end
    assert_empty @source.retired_credentials
  end

  test "create makes another secret in place of one that postie made" do
    post source_signing_secret_path(@source), params: { keep: "none" }
    assert_equal "postie did not make the secret of this source.", flash[:alert]

    @source.update!(signature_check: "github")
    assert_changes -> { @source.reload.signing_secret } do
      post source_signing_secret_path(@source), params: { keep: "none" }
    end
    assert_redirected_to source_path(@source)
    assert_equal "Made a new secret. The old one stopped working.", flash[:notice]
    assert_empty @source.retired_credentials
  end

  test "update without a check keeps no secret, and the source still opens" do
    @source.update!(signature_check: nil)

    patch source_signing_secret_path(@source), params: { source: { signing_secret: "whsec_test" } }

    assert_redirected_to source_path(@source)
    assert_equal "Turn on a signature check first.", flash[:alert]
    assert_nil @source.reload.signing_secret
    get source_path(@source)
    assert_response :success
  end

  test "update without a secret" do
    patch source_signing_secret_path(@source), params: { source: { signing_secret: " " } }

    assert_redirected_to source_path(@source)
    assert_equal "Paste the secret first.", flash[:alert]
  end
end
