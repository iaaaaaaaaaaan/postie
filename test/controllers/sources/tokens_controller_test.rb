require "test_helper"

class Sources::TokensControllerTest < ActionDispatch::IntegrationTest
  test "update replaces the URL of a source" do
    sign_in_as users(:one)
    source = sources(:github)

    assert_changes -> { source.reload.token } do
      patch source_token_path(source)
    end

    assert_redirected_to source_path(source)
    assert_equal "Replaced the URL of github.", flash[:notice]
  end
end
