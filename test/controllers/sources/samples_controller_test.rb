require "test_helper"
require "test_helpers/press_test_helper"

class Sources::SamplesControllerTest < ActionDispatch::IntegrationTest
  include PressTestHelper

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

  test "create sends the sample that a person picks for a first source, and leaves what sends to the first webhook" do
    @source.update_columns(kind: nil, name: Source::FIRST_NAME)

    post source_samples_path(@source, kind: "stripe")

    assert_equal "payment_intent.succeeded", Event.sole.name
    assert_equal [ nil, Source::FIRST_NAME ], [ @source.reload.kind, @source.name ]

    @source.receive(Webhook.new(body: { id: "evt_1", object: "event", type: "invoice.paid" }.to_json))
    assert_equal [ "stripe", "Stripe" ], [ @source.reload.kind, @source.name ]
  end

  test "create needs a kind that postie knows" do
    @source.update_columns(kind: nil)

    [ nil, "other" ].each do |kind|
      post source_samples_path(@source, kind:)
      assert_response :bad_request
    end
  end

  test "a person tries a signature check with a sample whose signature is wrong, and with one whose signature is right" do
    @source.update!(signature_check: "github")
    get source_path(@source)

    press "Send one with a wrong signature"
    assert_equal "Sent one with a wrong signature. postie answered 401 and kept no event.", flash[:notice]
    assert_empty Event.all
    assert_equal "The signature did not match.", @source.refused_requests.sole.reason

    follow_redirect!
    press "Send a sample"
    assert_equal "Sent a sample. It is event #{Event.sole.id}.", flash[:notice]
  end

  test "create says why postie refused a sample" do
    @source.update!(signature_check: "shopify")

    post source_samples_path(@source)

    assert_match(/\Apostie answered 401 to the sample\. postie had no secret to check x-shopify-hmac-sha256 with\. Paste /, flash[:alert])
  end
end
