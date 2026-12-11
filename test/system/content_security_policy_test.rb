require "application_system_test_case"

class ContentSecurityPolicyTest < ApplicationSystemTestCase
  test "a script injected into a page does not run" do
    visit new_session_path

    # Chrome refuses a script from a Turbo Stream even when the layout has `csp_meta_tag`, so this test renders a page.
    execute_script <<~JS
      const responseHTML = document.documentElement.outerHTML
        .replace("</body>", "<p>Injected text</p><script>window.injected = true</script></body>")
      Turbo.visit(location, { response: { statusCode: 200, responseHTML } })
    JS

    assert_text "Injected text"
    assert_nil evaluate_script("window.injected")
    assert_match "script-src", content_security_policy_violations.sole
  end
end
