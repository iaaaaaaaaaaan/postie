require "test_helper"

class Sources::SamplesControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:one)
    @source = sources(:github)
    Event.delete_all
  end

  test "create sends a sample of the kind of the source" do
    post source_samples_path(@source, kind: "stripe")

    event = Event.sole
    assert_redirected_to source_path(@source)
    assert_equal "Sent a sample. It is event #{event.id}.", flash[:notice]
    assert_equal "push", event.name
    assert event.answered_at
  end

  test "create leads back to the page that asked for the sample" do
    post source_samples_path(@source), headers: { "Referer" => "http://#{host}#{root_path(source_id: @source.id)}" }

    assert_redirected_to root_path(source_id: @source.id)
  end

  test "create sends the sample that a person picks for a first source" do
    @source.update_columns(kind: nil, name: Source::FIRST_NAME)

    post source_samples_path(@source, kind: "shopify")

    assert_equal [ "shopify", "Shopify" ], [ @source.reload.kind, @source.name ]
  end

  test "create needs a kind that postie knows" do
    @source.update_columns(kind: nil)

    [ nil, "other" ].each do |kind|
      post source_samples_path(@source, kind:)
      assert_response :bad_request
    end
  end

  test "create sends a sample with a wrong signature" do
    @source.update!(signature_check: "github")

    post source_samples_path(@source, forged: true)

    assert_equal "Sent one with a wrong signature. postie answered 401 and kept no event.", flash[:notice]
    assert_empty Event.all
    assert_equal "The signature did not match.", @source.refused_requests.sole.reason
  end

  test "create says why postie refused a sample" do
    @source.update!(signature_check: "shopify")

    post source_samples_path(@source)

    assert_match(/\Apostie answered 401 to the sample\. postie has no secret to check x-shopify-hmac-sha256 with yet\./, flash[:alert])
  end
end
