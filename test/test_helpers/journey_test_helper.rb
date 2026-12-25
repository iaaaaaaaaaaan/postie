require "test_helpers/running_postie"

# What the journeys after the first one share. They begin where that one ends, a day later, and run a real postie too. But for that
# day, they change and read only what a person or a service outside can. @slack stands in for Slack.
module JourneyTestHelper
  extend ActiveSupport::Concern

  included do
    teardown do
      FileUtils.cp @postie.log, Rails.root.join("tmp/screenshots/failures_#{name}.log") if @postie && !passed? # beside the screenshot
    ensure
      Capybara.app_host = nil
      @postie&.stop
    end
  end

  # News crosses several processes before a person sees it, so each step has more time than in the other tests.
  def run = using_wait_time(10) { super }

  private
    def start_postie
      @postie = RunningPostie.new
      Capybara.app_host = @postie.url
    end

    # The first journey, up to a message in Slack.
    def connect_stripe_to_slack(url)
      visit "/"
      fill_in "Email address", with: RunningPostie::OWNER_EMAIL
      fill_in "Password", with: RunningPostie::OWNER_PASSWORD
      click_on "Sign in"
      click_on "Stripe"
      @webhook_url = find(".code-block", text: "/hooks/", match: :first).find("code").text
      send_event "evt_1", "invoice.paid", customer_email: "ada@example.com"
      click_on "Slack"
      fill_in "Name", with: "billing"
      fill_in "Webhook URL", with: url
      click_on "Create destination"
      click_on "Create connection"
      click_on "Send it now"
      assert_message "Stripe invoice.paid · evt_1"
    end

    # As Stripe does.
    def send_event(id, type, **object)
      send_webhook @webhook_url, id:, object: "event", type:, data: { object: }
    end

    def send_webhook(url, **body)
      answer = Net::HTTP.post(URI(url), body.to_json, "content-type" => "application/json")
      assert_equal "202", answer.code, "What postie answered to the webhook"
    end

    def assert_message(text)
      message = @slack.messages.pop(timeout: Capybara.default_max_wait_time)
      assert message, "Slack did not get “#{text}”"
      assert_equal text, message["text"], "What Slack got next"
    end

    # postie waits for the answer to a message and sends one a second, so a second copy comes a few seconds after the first.
    def assert_no_other_message
      message = @slack.messages.pop(timeout: 5)
      assert_nil message, "Slack got “#{message&.fetch("text")}”, which should not come"
    end
end
