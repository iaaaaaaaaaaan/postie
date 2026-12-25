require "application_system_test_case"
require "test_helpers/running_postie"

# What a person does with postie from start to end. The journeys are the tests with a real postie, so only they prove that the
# web server, the job workers and the live stream work together. They change and read only what a person or a service
# outside can, so they leave the models alone.
class FirstMessageTest < ApplicationSystemTestCase
  setup do
    @postie = RunningPostie.new
    Capybara.app_host = @postie.url
  end

  teardown do
    FileUtils.cp @postie.log, Rails.root.join("tmp/screenshots/failures_#{name}.log") if @postie && !passed? # beside the screenshot
  ensure
    Capybara.app_host = nil
    @postie&.stop
  end

  # News crosses several processes before a person sees it, so each step has more time than in the other tests.
  def run = using_wait_time(10) { super }

  test "a new owner gets from an empty postie to messages in Slack" do
    sign_in
    assert_selector "h1", text: "What should postie listen to?"

    click_on "Stripe"
    assert_selector "h1", text: "Send a webhook here"
    webhook_url = find(".code-block", text: "/hooks/", match: :first).find("code").text
    take_a_moment
    execute_script "window.sameDocument = true"
    send_webhook webhook_url, id: "evt_1", object: "event", type: "invoice.paid"
    assert_selector "h1", text: "Where should it go?"
    assert_text "invoice.paid from Stripe is here"
    assert evaluate_script("window.sameDocument"), "The page moves on by itself, without a reload"

    click_on "Slack"
    fill_in "Name", with: "billing"
    fill_in "Webhook URL", with: "#{@postie.slack.url}/slow/2" # By its answer, the page is done reading itself after a load.
    click_on "Create destination"
    click_on "Create connection"
    assert_selector "h1", text: "Send the first message"
    assert_text "Stripe is connected to billing"

    click_on "Send it now"
    assert_message "Stripe invoice.paid · evt_1"
    assert_selector "h1", text: "billing has your first message"

    send_webhook webhook_url, id: "evt_2", object: "event", type: "invoice.payment_failed"
    assert_message "Stripe invoice.payment_failed · evt_2"
    assert_no_other_message
  end

  private
    def sign_in
      visit "/"
      fill_in "Email address", with: RunningPostie::OWNER_EMAIL
      fill_in "Password", with: RunningPostie::OWNER_PASSWORD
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
end
