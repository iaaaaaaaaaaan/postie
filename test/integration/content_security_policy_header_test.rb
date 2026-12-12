require "test_helper"

class ContentSecurityPolicyHeaderTest < ActionDispatch::IntegrationTest
  test "a script runs only if it comes from postie or has the nonce" do
    get new_session_path

    assert_empty script_sources.grep_v(/\A('self'|'nonce-[^']+')\z/)
  end

  test "each response has its own nonce" do
    get new_session_path
    first = script_sources
    get new_session_path

    assert_not_equal first, script_sources
  end

  private
    def script_sources
      directives = response.headers.fetch("Content-Security-Policy").split(";").to_h do |directive|
        name, *sources = directive.split
        [ name, sources ]
      end

      directives.fetch("script-src") { directives.fetch("default-src") }
    end
end
