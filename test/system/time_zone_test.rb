require "application_system_test_case"

# The browser says its zone in a cookie, and each page that postie makes after that is in it.
class TimeZoneTest < ApplicationSystemTestCase
  IS_UTC = "time[title$=UTC]" # The random URL of a source can have these letters too.

  setup do
    @source = sources(:github)
    @source.replace_token(keep: 7.days)
    @source.retired_credentials.sole.update_columns(works_until: Time.utc(2030, 12, 26, 15, 30))
    @source.receive(Webhook.new(body: "{"))
    @refused = @source.refused_requests.sole.tap { it.update_columns(created_at: 1.day.ago.utc.change(hour: 15, min: 30)) }
    @source.events.create!(headers: {}, body: "{}", created_at: Time.utc(2026, 12, 19, 18, 30))
  end

  test "the page after a sign-in is in the zone of the browser already" do
    visit source_path(@source)
    fill_in "Email address", with: "one@example.com"
    fill_in "Password", with: "password"
    click_on "Sign in", exact: true

    assert_text "Works until 00:30 on December 27"
    assert_no_selector IS_UTC
  end

  test "the wire reads itself again when it came in UTC, and when it is open during a trip" do
    sign_in_as users(:one)
    forget_zone
    visit root_path
    assert_selector IS_UTC
    assert_selector ".line-time[title$=' 3:30:00 AM KST']", text: "03:30:00"
    assert_no_selector IS_UTC

    browser_in "America/New_York"
    come_back
    assert_selector ".line-time[title$=' 1:30:00 PM EST']", text: "13:30:00"
  end

  test "any other page keeps its times until the next visit, and says so when they are UTC" do
    sign_in_as users(:one)
    forget_zone
    visit source_refused_request_path(@source, @refused)
    assert_text "Received (UTC)\n#{received_in "UTC"}"
    page.refresh
    assert_text "Received\n#{received_in "Asia/Seoul"}"

    browser_in "America/New_York"
    click_on @source.name
    click_on "See it"
    assert_text "Received\n#{received_in "America/New_York"}"

    browser_in "Asia/Seoul"
    come_back
    page.refresh
    assert_text "Received\n#{received_in "Asia/Seoul"}"
  end

  private
    def received_in(zone) = @refused.created_at.in_time_zone(zone).strftime("%F %T")

    # An open page would say it again as it goes.
    def forget_zone
      visit "about:blank"
      page.driver.browser.execute_cdp("Network.deleteCookies", name: "time_zone", domain: "127.0.0.1")
    end

    def come_back
      execute_script "document.dispatchEvent(new Event('visibilitychange'))"
    end
end
