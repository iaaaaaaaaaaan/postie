require "minitest/autorun"
require "capybara/minitest"
require "selenium-webdriver"
require "net/http"
require "json"
require_relative "postie"

Capybara.register_driver :chrome do |app|
  options = Selenium::WebDriver::Chrome::Options.new(args: %w[ --headless=new --window-size=1280,900 ])
  # While Chrome checks passwords for leaks, a page can stop receiving keystrokes after a sign-in.
  options.add_preference "profile.password_manager_leak_detection", false
  Capybara::Selenium::Driver.new(app, browser: :chrome, options:)
end

Capybara.default_driver = :chrome
Capybara.run_server = false
Capybara.default_max_wait_time = 10

# What a person does with postie from start to end, in a browser, against a server with its job workers. It changes and
# reads only what a person or a service outside can, so it has no access to the models.
class JourneyTest < Minitest::Test
  include Capybara::DSL, Capybara::Minitest::Assertions

  def setup
    @postie = Postie.new
    Capybara.app_host = @postie.url
  end

  def teardown
    keep_evidence if @postie && !passed?
    page.quit
  ensure
    @postie&.stop
  end

  private
    def sign_in
      visit "/"
      fill_in "Email address", with: Postie::OWNER_EMAIL
      fill_in "Password", with: Postie::OWNER_PASSWORD
      click_on "Sign in"
    end

    # As the service of a source does.
    def send_webhook(url, **body)
      answer = Net::HTTP.post(URI(url), body.to_json, "content-type" => "application/json")
      assert_equal "202", answer.code, "What postie answered to the webhook"
    end

    # A person takes a moment here. A live page reads itself again a second after it loads, so what came before that would
    # show even if the stream brought nothing.
    def take_a_moment = sleep(3)

    def assert_message(text)
      message = @postie.slack.messages.pop(timeout: Capybara.default_max_wait_time)
      assert message, "Slack did not get “#{text}”"
      assert_equal text, message["text"]
    end

    # postie waits for the answer to a message and sends one a second, so a second copy comes a few seconds after the first.
    def assert_no_other_message
      assert_nil @postie.slack.messages.pop(timeout: 5), "Slack got one more message"
    end

    def keep_evidence
      evidence = File.expand_path("tmp/screenshots/#{self.class}-#{name}")
      save_screenshot "#{evidence}.png"
      FileUtils.cp @postie.log, "#{evidence}.log"
    end
end
