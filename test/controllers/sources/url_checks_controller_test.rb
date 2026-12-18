require "test_helper"

class Sources::UrlChecksControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:one)
    @source = sources(:github)
  end

  test "create sends the check of the sender" do
    @source.update!(kind: "trello")
    get source_path(@source)
    assert_select "form[action=?] button", source_url_checks_path(@source), "Send Trello's check"

    post source_url_checks_path(@source)

    assert_redirected_to @source
    assert_equal "Sent Trello's check. postie answered 200.", flash[:notice]
    assert_equal "Sent from this page. Trello can make the webhook.", @source.url_checks.sole.note
  end

  test "create sends no check that its sender does not make, or that leaves something behind" do
    [ nil, "github", "asana", "sns" ].each do |kind|
      @source.update_columns(kind:)

      post source_url_checks_path(@source)

      assert_response :bad_request
    end
    assert_empty UrlCheck.all
  end
end
