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
    @slack = Workspace.new
    connect_github_to_slack @old_url = make_webhook("old")
    @postie.wait_a_day
  end

  teardown { @slack&.stop }

  test "an owner sees why messages fail, repairs the destination, and Slack gets each of them once" do
    visit "/"
    click_on "Connections"
    assert_selector "h1", text: "Connections"

    delete_webhook @old_url
    @github.push "Round prices to the cent", by: "ben"
    @github.push "Keep the cart after a sign-in", by: "cleo"
    @github.push "Say when an item is sold out", by: "dan"
    assert_selector ".shell-alarm", text: "3 failed", normalize_ws: true

    click_on "Show them"
    assert_selector "h1", text: "The wire"
    assert_selector ".list-item", text: "engineering does not take what postie sends"
    assert_text "Slack answered 404 Not Found. Nothing is at this URL."

    click_on "Edit engineering"
    fill_in "Webhook URL", with: make_webhook("new")
    click_on "Save"
    assert_text "Updated engineering."

    click_on "Send all 3 again"
    assert_message "ben pushed to main: Round prices to the cent · acme/shop"
    assert_message "cleo pushed to main: Keep the cart after a sign-in · acme/shop"
    assert_message "dan pushed to main: Say when an item is sold out · acme/shop"
    assert_selector ".list-item", text: "engineering delivers again"
    assert_no_selector ".shell-alarm"

    @github.push "Show prices with tax", by: "eve"
    assert_message "eve pushed to main: Show prices with tax · acme/shop"
    assert_no_other_message
  end

  private
    # As somebody does in Slack.
    def make_webhook(name) = @slack.make_webhook(name)
    def delete_webhook(url) = @slack.delete_webhook(url)
end
