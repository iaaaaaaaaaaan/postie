require "test_helper"

# Capybara 3.40 resets by clearing storage for the origin "*", which Chrome 158 and later reject.
# Delete this after a Capybara release includes https://github.com/teamcapybara/capybara/pull/2868.
Capybara::Selenium::Driver::ChromeDriver.prepend(Module.new do
  private
    def execute_cdp(command, params = {})
      params[:origin] == "*" ? super("Network.clearBrowserCookies") : super
    end
end)

# On a busy computer, the page after a sign-in or a save takes longer than the 2 seconds that Capybara waits.
Capybara.default_max_wait_time = 10

class ApplicationSystemTestCase < ActionDispatch::SystemTestCase
  include ActionMailer::TestHelper

  # While Chrome checks passwords for leaks, a page can stop receiving keystrokes after a sign-in.
  driven_by :selenium, using: :headless_chrome, screen_size: [ 1400, 1400 ] do |options|
    options.add_preference "profile.password_manager_leak_detection", false
  end

  # Not the zone of the computer, which is UTC in one place and not in another.
  setup { browser_in "Asia/Seoul" }
  setup { url_helpers.default_url_options = { path_params: { project_id: projects(:main).id } } }
  teardown { assert_empty content_security_policy_violations }

  def browser_in(zone)
    page.driver.browser.execute_cdp("Emulation.setTimezoneOverride", timezoneId: zone)
  end

  # Reading Chrome's log also clears it.
  def content_security_policy_violations
    page.driver.browser.logs.get(:browser).map(&:message).grep(/Content Security Policy/)
  end

  def sign_in_as(user, password: "password")
    visit new_session_path
    fill_in "Email address", with: user.email_address
    fill_in "Password", with: password
    click_on "Sign in"
    assert_selector ".shell-place[aria-current=page]", text: /wire/i
  end
end
