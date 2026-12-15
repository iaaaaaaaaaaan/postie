require "test_helper"

class IconsTest < ActionDispatch::IntegrationTest
  test "every icon a page links to loads as its declared type" do
    get new_session_path
    icons = css_select("link[rel=icon], link[rel=apple-touch-icon]").map { |link| [ link["href"], link["type"] ] }

    assert_equal 3, icons.size
    icons.each do |href, type|
      get href

      assert_response :success
      assert_equal type, response.media_type
    end
  end

  test "the logo is the face on the browser tab" do
    get new_session_path

    assert_equal css_select("link[rel=icon][type='image/svg+xml']").sole["href"], css_select(".brand img").sole["src"]
  end
end
