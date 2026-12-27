require "test_helper"

class Sources::SigningSecretsControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:one)
    @source = sources(:github)
    @source.update!(signature_check: "github")
  end

  test "update keeps the old secret working for a time" do
    old = @source.signing_secret

    patch source_signing_secret_path(@source), params: { source: { signing_secret: "new" } }
    assert_response :bad_request

    patch source_signing_secret_path(@source), params: { source: { signing_secret: "new" }, keep: "day" }
    assert_equal "Saved the secret. The old one works for 1 day more.", flash[:notice]
    assert_equal [ "new", old ], [ @source.reload.signing_secret, @source.retired_credentials.sole.signing_secret ]
  end

  test "create makes another secret in place of one that postie made" do
    assert_changes -> { @source.reload.signing_secret } do
      post source_signing_secret_path(@source), params: { keep: "none" }
    end
    assert_redirected_to source_path(@source)
    assert_equal "Made a new secret. The old one stopped working.", flash[:notice]
    assert_empty @source.retired_credentials

    @source.paste_signing_secret("a secret of the sender")
    post source_signing_secret_path(@source), params: { keep: "none" }
    assert_equal "postie did not make the secret of this source.", flash[:alert]
  end

  test "create puts another secret in the place of one that waits, and nothing of that one works on" do
    source = Source.create!(name: "GitHub", kind: "github")
    old = source.signing_secret
    get source_path(source)
    assert_select "#replace-signing-secret select", 0

    post source_signing_secret_path(source), params: { keep: css_select("#replace-signing-secret input[name=keep]").sole["value"] }

    assert_equal "Made a new secret.", flash[:notice]
    assert_not_includes [ nil, old ], source.reload.signing_secret
    assert_empty source.retired_credentials
  end

  test "update without a check keeps no secret, and the source still opens" do
    @source.update!(signature_check: nil)

    patch source_signing_secret_path(@source), params: { source: { signing_secret: "a secret" }, keep: "none" }

    assert_redirected_to source_path(@source)
    assert_equal "Turn on a signature check first.", flash[:alert]
    assert_nil @source.reload.signing_secret
    get source_path(@source)
    assert_response :success
  end

  test "update takes no text that cannot be a secret of Standard Webhooks" do
    @source.update!(signature_check: "generic")

    assert_no_changes -> { @source.reload.signing_secret } do
      patch source_signing_secret_path(@source), params: { source: { signing_secret: "a secret" }, keep: "none" }
    end
    assert_equal StandardWebhooks::NOT_A_SECRET, flash[:alert]
  end

  test "update without a secret" do
    patch source_signing_secret_path(@source), params: { source: { signing_secret: " " }, keep: "none" }

    assert_redirected_to source_path(@source)
    assert_equal "Paste the secret first.", flash[:alert]
  end
end
