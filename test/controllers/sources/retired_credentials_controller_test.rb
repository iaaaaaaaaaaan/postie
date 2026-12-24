require "test_helper"

class Sources::RetiredCredentialsControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:one)
    @source = sources(:github)
  end

  test "the source page says until when an old URL works, and how much still comes by it" do
    travel_to Time.utc(2026, 12, 11, 12, 0)
    @source.replace_token(keep: 7.days)
    old_url = @source.retired_credentials.sole

    get source_path(@source)
    assert_select ".list-item", /The old URL works until 12:00 UTC on December 18\.\s+Quiet\s+Nothing came by it yet\./

    2.times { @source.receive(Webhook.new(body: "{}", old_url_id: old_url.id)) }
    travel 5.minutes
    get source_path(@source)
    assert_select ".list-item", /Still used\s+2 events came by it\. The last one came 5 minutes ago\./

    travel 1.hour
    get source_path(@source)
    assert_select ".list-item", /Quiet\s+2 events came by it\. The last one came about 1 hour ago\./

    travel 7.days
    get source_path(@source)
    assert_select ".list-item", text: /The old URL/, count: 0
  end

  test "destroy stops an old URL early" do
    old_token = @source.token
    @source.replace_token(keep: 7.days)

    delete source_retired_credential_path(@source, @source.retired_credentials.sole)

    assert_redirected_to @source
    assert_equal "The old URL stopped working.", flash[:notice]
    post hook_path(old_token), params: +"{}"
    assert_response :not_found
  end

  test "destroy stops an old secret early" do
    @source.update!(signature_check: "github")
    @source.remake_signing_secret(keep: 7.days)
    get source_path(@source)
    assert_select ".list-item", /The old secret works until/

    delete source_retired_credential_path(@source, @source.retired_credentials.sole)

    assert_equal "The old secret stopped working.", flash[:notice]
    assert_empty @source.retired_credentials.reload
  end

  test "destroy finds only the old ones of its source" do
    @source.replace_token(keep: 7.days)

    delete source_retired_credential_path(sources(:shop), @source.retired_credentials.sole)

    assert_response :not_found
  end
end
