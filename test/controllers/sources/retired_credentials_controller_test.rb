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
    assert_select ".list-item", /Old URL\s+Quiet\s+Works until 12:00 UTC on December 18\. Nothing came by it yet\./

    2.times { @source.receive(Webhook.new(body: "{}", old_url_id: old_url.id)) }
    travel 5.minutes
    get source_path(@source)
    assert_select ".list-item", /Still used\s+Works until 12:00 UTC on December 18\. 2 events came by it, the last one 5 min ago\./

    travel 1.hour
    get source_path(@source)
    assert_select ".list-item", /Quiet\s+Works until 12:00 UTC on December 18\. 2 events came by it, the last one 1 h ago\./

    travel 7.days
    get source_path(@source)
    assert_select ".list-item", text: /Works until/, count: 0
  end

  test "several old URLs have one title and a line each, and it says when one of them is still used" do
    travel_to Time.utc(2026, 12, 11, 12, 0)
    [ 1.day, 7.days ].each { |keep| @source.replace_token(keep:) }
    @source.receive(Webhook.new(body: "{}", old_url_id: @source.retired_credentials.maximum(:id)))

    get source_path(@source)

    assert_select ".list-item", /Old URLs\s+Still used/
    assert_equal [ "Works until 12:00 UTC on December 12. Nothing came by it yet.", "Works until 12:00 UTC on December 18. 1 event came by it, the last one just now." ], css_select(".old-ones li > p").map { it.text.squish }
    assert_equal @source.retired_credentials.order(:id).map { source_retired_credential_path(@source, it) }, css_select(".old-ones form").pluck("action")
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
    assert_select ".list-item", /Old secret\s+Quiet\s+Works until/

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
