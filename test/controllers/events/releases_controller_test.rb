require "test_helper"
require "test_helpers/press_test_helper"

class Events::ReleasesControllerTest < ActionDispatch::IntegrationTest
  include PressTestHelper

  setup do
    sign_in_as users(:one)
    @source = sources(:github)
    @original, @repeat = Array.new(2) { @source.receive(Webhook.new(headers: { "x-github-event" => "push", "x-github-delivery" => "72d3162e" }, body: "{}")) }
  end

  test "a person sends a repeat anyway" do
    2.times { |number| Connection.create!(source: @source, destination: Destination::Slack.create!(name: number, webhook_url: "http://127.0.0.1:9/a"), transform: sending("Hello")) }

    get event_path(@repeat)
    assert_select ".list-item", /Not sent\s+Repeat\s+github got the same id, 72d3162e, within 7 days\. This repeats event #{@original.id}\./
    assert_select "a[href=?]", event_path(@original), "event #{@original.id}"

    press "Send anyway"
    assert_redirected_to @repeat
    assert_equal "Sent event #{@repeat.id} to 2 connections.", flash[:notice]

    get event_path(@repeat)
    assert_select "p", /This repeats event #{@original.id}\. A person sent it anyway at /
    assert_select "button", text: "Send anyway", count: 0

    post event_release_path(@repeat)
    assert_equal "postie sent this event already.", flash[:alert]
    assert_equal 2, @repeat.deliveries.count
  end

  test "a person sends an event that came before its connection, from the wire, and its page says so" do
    post event_release_path(@original), headers: { "Referer" => "http://#{host}/" }
    assert_redirected_to root_path
    assert_equal "github has no connection that can send it.", flash[:alert]

    Connection.create!(source: @source, destination: destinations(:deploys), transform: sending("Hello"))
    get event_path(@original)
    assert_select ".list-item", /Not sent\s+Arrived before its connection/
    post event_release_path(@original)
    assert_redirected_to @original
    assert_equal "Sent event #{@original.id} to 1 connection.", flash[:notice]

    post event_release_path(@original)
    assert_equal "postie sent this event already.", flash[:alert]
    assert_equal [ @original ], Delivery.all.map(&:event)
  end

  test "a repeat without a connection stays held back" do
    post event_release_path(@repeat)

    assert_redirected_to @repeat
    assert_equal "github has no connection that can send it.", flash[:alert]
    assert @repeat.reload.held_back?
  end

  test "a repeat does not link to an event that is gone" do
    @original.destroy!

    get event_path(@repeat)

    assert_select ".list-item", /This repeats event #{@original.id}, which is gone\./
    assert_select "a[href=?]", event_path(@original.id), count: 0
  end
end
