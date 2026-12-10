require "test_helper"

# Capybara 3.40 resets by clearing storage for the origin "*", which Chrome 158 and later reject.
# Delete this after a Capybara release includes https://github.com/teamcapybara/capybara/pull/2868.
Capybara::Selenium::Driver::ChromeDriver.prepend(Module.new do
  private
    def execute_cdp(command, params = {})
      params[:origin] == "*" ? super("Network.clearBrowserCookies") : super
    end
end)

class ApplicationSystemTestCase < ActionDispatch::SystemTestCase
  driven_by :selenium, using: :headless_chrome, screen_size: [ 1400, 1400 ]
end
