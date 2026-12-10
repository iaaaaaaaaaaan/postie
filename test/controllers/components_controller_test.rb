require "test_helper"

class ComponentsControllerTest < ActionDispatch::IntegrationTest
  test "the gallery and the explorer link to each other" do
    get components_url
    assert_select "main a[href=?]", components_explorer_path

    get components_explorer_url
    assert_select "main a[href=?]", components_path
  end

  test "the sample forms lead back to the gallery" do
    post components_url
    assert_redirected_to components_url

    delete components_url
    assert_redirected_to components_url
  end

  test "the layer order loads before the other stylesheets" do
    get components_url
    stylesheets = css_select("link[rel=stylesheet]").map { |link| link["href"][%r{/assets/(.+)-\h+\.css}, 1] }

    assert_equal "application", stylesheets.first
    assert_includes stylesheets, "ui/tokens"
  end
end
