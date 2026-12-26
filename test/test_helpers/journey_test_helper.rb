require "test_helpers/github_repository"
require "test_helpers/running_postie"

# What the journeys share. They are the tests with a real postie, so only they prove that the web server, the job workers and the live
# stream work together. They change and read only what a person or a service outside can, but for the day that passes before some of
# them, so they leave the models alone. @github is a repository whose people work, and @slack stands in for Slack.
module JourneyTestHelper
  extend ActiveSupport::Concern

  included do
    setup do
      @github = GithubRepository.new
      @postie = RunningPostie.new
      @slack = @postie.slack
      Capybara.app_host = @postie.url
    end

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
    def sign_in
      visit "/"
      fill_in "Email address", with: RunningPostie::OWNER_EMAIL
      fill_in "Password", with: RunningPostie::OWNER_PASSWORD
      click_on "Sign in"
    end

    # The first journey, up to a message in Slack, by a person who gives GitHub a secret too.
    def connect_github_to_slack(url, **webhook)
      sign_in
      click_on "GitHub"
      click_on "Name, signature check and more"
      find("summary", exact_text: "Change").click
      select "GitHub", from: "Check each webhook"
      click_on "Save"
      @github.add_webhook value_of("Webhook URL"), secret: value_of("Signing secret"), by: "ada", **webhook

      click_on "The wire"
      click_on "Slack"
      fill_in "Name", with: "engineering"
      fill_in "Webhook URL", with: url
      click_on "Create destination"
      click_on "Create connection"
      click_on "Send it now"
      assert_message "ada connected GitHub · acme/shop"
    end

    def value_of(title) = find(".list-item", text: title).find("code", match: :first).text

    def assert_message(text)
      message = @slack.messages.pop(timeout: Capybara.default_max_wait_time)
      assert message, "Slack did not get “#{text}”"
      assert_equal text, as_read(message), "What Slack got next"
    end

    # A person in Slack reads the words of a link, and not where it leads.
    def as_read(message) = message["text"].gsub(%r{<https?://[^|>]+\|([^>]+)>}, '\1')

    # postie waits for the answer to a message and sends one a second, so a second copy comes a few seconds after the first.
    def assert_no_other_message
      message = @slack.messages.pop(timeout: 5)
      assert_nil message, "Slack got “#{message && as_read(message)}”, which should not come"
    end
end
