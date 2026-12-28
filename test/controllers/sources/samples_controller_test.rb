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
    post source_samples_path(@source, kind: "sns")

    event = Event.sole
    assert_redirected_to source_path(@source)
    assert_equal "Sent a sample. It is event #{event.id}.", flash[:notice]
    assert_equal "push", event.name
  end

  test "create leads back to the page that asked for the sample" do
    post source_samples_path(@source), headers: { "Referer" => "http://#{host}#{wire_path(source_id: @source.id)}" }

    assert_redirected_to wire_path(source_id: @source.id)
  end

  test "create sends the sample that a person picks for a first source, and leaves what sends to the first webhook" do
    @source.update_columns(kind: nil, name: Source::FIRST_NAME)

    post source_samples_path(@source, kind: "sns")

    assert_equal "ALARM: checkout-5xx in US West (Oregon)", Event.sole.name
    assert_equal [ nil, Source::FIRST_NAME ], [ @source.reload.kind, @source.name ]

    @source.receive(Webhook.new(headers: { "x-github-event" => "push" }, body: "{}"))
    assert_equal [ "github", "GitHub" ], [ @source.reload.kind, @source.name ]
  end

  test "create needs a kind that postie knows" do
    @source.update_columns(kind: nil)

    [ nil, "other" ].each do |kind|
      post source_samples_path(@source, kind:)
      assert_response :bad_request
    end
  end

  test "a sample passes the signature check of its source" do
    @source.update!(signature_check: "github")
    get source_path(@source)

    press "Send a sample"

    assert_equal "Sent a sample. It is event #{Event.sole.id}.", flash[:notice]
  end
end
