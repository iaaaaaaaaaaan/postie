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

  test "the stylesheets lead to the font of the app, by the name that text asks for" do
    get components_url
    styles = css_select("link[rel=stylesheet]").map { get it["href"]; response.body }.join
    face = styles[/@font-face\s*\{[^}]*\}/].to_s
    name, url = face[/font-family:\s*["']?([\w ]+)/, 1], face[/url\(["']?([^"')]+)/, 1]

    assert name && url, "no font with a name and a URL in #{face.inspect}"
    assert_match(/--font-sans:\s*["']?#{name}["']?,/, styles)
    get url
    assert_equal "wOF2", response.body.first(4), "#{url} is no font"
  end
end
