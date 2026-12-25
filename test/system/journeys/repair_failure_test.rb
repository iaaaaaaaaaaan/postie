require "application_system_test_case"
require "test_helpers/journey_test_helper"

# A person learns that a destination is broken, repairs it, and gets what did not arrive.
class RepairFailureTest < ApplicationSystemTestCase
  include JourneyTestHelper

  # Slack with webhook URLs that people make and delete. Its messages are those that it took.
  class Workspace
    attr_reader :messages

    def initialize
      @webhooks, @messages = Set.new, Queue.new
      @server = FakeSlack.new { answer(it) }
    end

    def make_webhook(name) = "#{@server.url}/services/#{name}".tap { @webhooks << it }
    def delete_webhook(url) = @webhooks.delete(url)
    def stop = @server.stop

    private
      def answer(env)
        return [ 404, {}, [ "no_service" ] ] unless @webhooks.include?("#{@server.url}#{env["PATH_INFO"]}")

        @messages << env["message"]
        [ 200, {}, [ "ok" ] ]
      end
  end

  setup do
    start_postie
    @slack = Workspace.new
    connect_stripe_to_slack @old_url = make_webhook("old")
    @postie.wait_a_day
  end

  teardown { @slack&.stop }

  test "an owner sees why messages fail, repairs the destination, and Slack gets each of them once" do
    visit "/"
    click_on "Connections"
    assert_selector "h1", text: "Connections"

    delete_webhook @old_url
    send_payment "evt_2"
    send_payment "evt_3"
    send_payment "evt_4"
    assert_selector ".shell-alarm", text: "3 failed", normalize_ws: true

    click_on "Show them"
    assert_selector "h1", text: "The wire"
    assert_selector ".list-item", text: "billing does not take what postie sends"
    assert_text "Slack answered 404 Not Found. Nothing is at this URL."

    click_on "Edit billing"
    fill_in "Webhook URL", with: make_webhook("new")
    click_on "Save"
    assert_text "Updated billing."

    click_on "Send all 3 again"
    assert_message "Stripe invoice.paid · evt_2"
    assert_message "Stripe invoice.paid · evt_3"
    assert_message "Stripe invoice.paid · evt_4"
    assert_selector ".list-item", text: "billing delivers again"
    assert_no_selector ".shell-alarm"

    send_payment "evt_5"
    assert_message "Stripe invoice.paid · evt_5"
    assert_no_other_message
  end

  private
    # As somebody does in Slack.
    def make_webhook(name) = @slack.make_webhook(name)
    def delete_webhook(url) = @slack.delete_webhook(url)

    def send_payment(id) = send_event(id, "invoice.paid")
end
