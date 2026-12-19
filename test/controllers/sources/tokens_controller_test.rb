require "test_helper"

class Sources::TokensControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:one)
    @source = sources(:github)
    @old_token = @source.token
  end

  test "update replaces the URL of a source, and the old one works for the time that a person picks" do
    { "hour" => "1 hour", "day" => "1 day", "week" => "7 days" }.each do |keep, time|
      patch source_token_path(@source), params: { keep: }
      assert_redirected_to source_path(@source)
      assert_equal "Replaced the URL of github. The old one works for #{time} more.", flash[:notice]
    end

    post hook_path(@old_token), params: +"{}"
    assert_response :accepted
    post hook_path(@source.reload.token), params: +"{}"
    assert_response :accepted
    assert_equal [ @source.retired_credentials.order(:id).first.id, nil ], Event.order(:id).last(2).map(&:old_url_id)
  end

  test "update can stop the old URL at once" do
    patch source_token_path(@source), params: { keep: "none" }

    assert_equal "Replaced the URL of github. The old one stopped working.", flash[:notice]
    post hook_path(@old_token), params: +"{}"
    assert_response :not_found
  end

  test "update needs to know how long the old URL works" do
    [ {}, { keep: "year" } ].each do |params|
      patch(source_token_path(@source), params:)
      assert_response :bad_request
    end
    assert_equal @old_token, @source.reload.token
  end
end
