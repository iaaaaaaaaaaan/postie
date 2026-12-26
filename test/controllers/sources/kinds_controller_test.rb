require "test_helper"

class Sources::KindsControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:one)
    [ Event, Source ].each(&:delete_all)
    @source = Source.create!(name: "GitHub", kind: "github")
  end

  test "update changes the service of the source that waits, and its name with it, and keeps the URL" do
    before = @source.slice(:id, :token)

    { "sns" => [ "Amazon SNS", "sns", nil ], "" => [ "Webhooks", nil, nil ], "github" => [ "GitHub", "github", nil ] }.each do |kind, expected|
      change_to kind

      assert_redirected_to root_path
      assert_equal expected, [ source.name, source.kind, flash[:notice] ]
    end
    assert_equal before, source.slice(:id, :token)
  end

  test "after an update, the wire says nothing of a check that the service before made" do
    @source.update!(kind: "sns")
    @source.receive(Webhook.new(headers: { "x-amz-sns-message-type" => "UnsubscribeConfirmation" }, body: "{}"))
    get root_path
    assert_select ".beacon .alert", /Amazon SNS checked this URL/

    change_to "github"
    get root_path
    assert_select ".beacon", { text: /checked this URL/, count: 0 }
  end

  test "update keeps a name that a person gave" do
    @source.update!(name: "Shop payments")

    change_to "sns"
    assert_equal [ "Shop payments", "sns" ], source.values_at(:name, :kind)

    change_to ""
    assert_equal [ "Shop payments", nil ], source.values_at(:name, :kind)
  end

  test "update turns off the signature check of another service, says so, and lets in what the new one sends" do
    @source.update!(signature_check: "github")

    change_to "sns"

    assert_equal [ nil, nil ], source.values_at(:signature_check, :signing_secret)
    assert_equal "postie checks no signatures now, because that check was for another service.", flash[:notice]
    assert_instance_of Event, source.receive(source.sample(source.sender))
  end

  test "update keeps the signature check of the service that a person picks" do
    @source.update!(kind: nil, signature_check: "github")
    @source.paste_signing_secret("a secret")

    change_to "github"

    assert_equal [ "github", "a secret" ], source.values_at(:signature_check, :signing_secret)
    assert_nil flash[:notice]
  end

  test "update leaves a source with an event as it is" do
    @source.receive(@source.sample(@source.sender))

    assert_no_changes -> { source.attributes } do
      change_to "sns"
    end

    assert_redirected_to root_path
    assert_equal "GitHub has an event already, so postie changed nothing. You can still edit it under Sources.", flash[:alert]
  end

  test "update takes only a service that postie knows" do
    change_to "smtp"

    assert_response :unprocessable_content
    assert_equal "github", source.kind
  end

  test "update is one change in the log, which a person can undo, and a second press is none" do
    assert_difference -> { Change.count } => 1 do
      2.times { change_to "sns" }
    end

    post change_undo_path(Change.last)
    assert_equal [ "GitHub", "github" ], source.values_at(:name, :kind)

    [ "sns", "github" ].each { change_to it }
    post change_undo_path(Change.last)
    assert_equal [ "Amazon SNS", "sns", nil ], source.values_at(:name, :kind, :signing_secret)
  end

  test "update leads back to the wire that a person came from" do
    get root_path(source_id: @source.id)
    patch source_kind_path(@source), params: { source: { kind: "sns" } }, headers: { "Referer" => request.url }

    assert_redirected_to root_path(source_id: @source.id)
  end

  private
    def change_to(kind)
      patch source_kind_path(@source), params: { source: { kind: } }
    end

    def source = Source.find(@source.id)
end
