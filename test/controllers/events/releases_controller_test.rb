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
    assert_select ".list-item", /Not sent\s+Repeat\s+github sent the same id, 72d3162e, again within 7 days\. This repeats event #{@original.id}\. This event would go to 0 and 1\./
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

  test "a person sends an event that came before its connection, from the wire and from its page" do
    post event_release_path(@original), headers: { "Referer" => "http://#{host}/" }
    assert_redirected_to root_path
    assert_equal "github has no connection that can send it.", flash[:alert]

    Connection.create!(source: @source, destination: destinations(:deploys), transform: sending("Hello"))
    get event_path(@original)
    assert_select ".list-item", /Not sent\s+Arrived before its connection/
    press "Send it now"
    assert_redirected_to @original
    assert_equal "Sent event #{@original.id} to 1 connection.", flash[:notice]

    post event_release_path(@original)
    assert_equal "postie sent this event already.", flash[:alert]
    assert_equal [ @original ], Delivery.all.map(&:event)
  end

  test "an event that lost its connection may have arrived, so it goes again only after a question" do
    slack = ->(name) { Connection.create!(source: @source, destination: Destination::Slack.create!(name:, webhook_url: "http://127.0.0.1:9/a"), transform: sending("Hello")) }
    {
      "the connection" => ->(old) { old.destroy! },
      "its destination" => ->(old) { old.destination.destroy! },
      "the connection, at another source by then" => ->(old) { old.update!(source: sources(:shop)) && old.destroy! }
    }.each do |what, delete|
      old = slack["old"]
      event = @source.receive(Webhook.new(body: "{}"))
      Current.set(actor: users(:one)) { delete[old] }
      get event_path(event)
      assert_select ".list-item", /May have arrived\s+Connection deleted\s+A connection of github was deleted after this event came, and its deliveries with it\. Once there is another, you can send this event from here\.\s+Send it somewhere\z/, what

      new = slack["new"]
      get event_path(event)
      assert_equal [ "Send it now…" ], css_select(".list-actions button").reject { it.ancestors("dialog").any? }.map { it.text.squish }, what
      assert_select "dialog", /Send it to new\?.*If new has it already, it gets it twice\./m, what
      press "Send it now"
      assert_equal "Sent event #{event.id} to 1 connection.", flash[:notice], what
      assert_equal [ new ], event.deliveries.map(&:connection), what

      Current.set(actor: users(:one)) { new.destroy! }
    end
  end

  test "only a deletion that happened after an event came speaks of its deliveries" do
    connect = -> { Connection.create!(source: @source, destination: destinations(:deploys), transform: sending("Hello")) }
    Current.set(actor: users(:one)) { connect.call.destroy! }
    travel 1.minute
    event = @source.receive(Webhook.new(body: "{}"))
    travel 1.minute
    taken_back = connect.call
    Current.set(actor: users(:one)) { taken_back.delete_later }
    Change::Undo.new(Change.last, by: users(:one)).run

    get event_path(event)

    assert_select ".list-item", /Not sent\s+Arrived before its connection\s+A connection sends what comes after it was made\.\s+Send it now\z/
  end

  test "an event that is older than the connection that was deleted cannot have arrived there, unless a person sent it" do
    event = @source.receive(Webhook.new(body: "{}"))
    travel 1.minute
    connect = ->(source) { Connection.create!(source:, destination: destinations(:deploys), transform: sending("Hello")) }
    state = -> { Event.find(event.id).undelivered_state }

    # One of another source goes along with their destination, and says nothing of this event.
    travel_to(1.hour.ago) { connect[sources(:shop)] }
    connect[@source]
    Current.set(actor: users(:one)) { destinations(:deploys).destroy! }
    assert_equal :not_connected, state.call

    late = Connection.create!(source: @source, destination: Destination::Slack.create!(name: "late", webhook_url: "http://127.0.0.1:9/a"), transform: sending("Hello"))
    assert_equal :before_connection, state.call
    post event_release_path(event)
    travel 1.minute
    Current.set(actor: users(:one)) { late.destroy! }
    assert_equal :connection_deleted, state.call
  end

  test "an event may have arrived at a deleted connection that is older than the change log" do
    old = Connection.create!(source: @source, destination: destinations(:deploys), transform: sending("Hello"))
    Change.delete_all
    travel 1.minute
    event = @source.receive(Webhook.new(body: "{}"))
    travel 1.minute
    Current.set(actor: users(:one)) { old.destination.destroy! }

    assert_equal :connection_deleted, Event.find(event.id).undelivered_state
  end

  test "a repeat that a person sent anyway goes again once its connection was deleted" do
    connect = -> { Connection.create!(source: @source, destination: destinations(:deploys), transform: sending("Hello")) }
    old = connect.call
    post event_release_path(@repeat)
    Current.set(actor: users(:one)) { old.destroy! }
    connect.call

    get event_path(@repeat)
    assert_select ".list-item", /May have arrived\s+Connection deleted/
    press "Send it now"

    assert_equal "Sent event #{@repeat.id} to 1 connection.", flash[:notice]
    post event_release_path(@repeat)
    assert_equal [ "postie sent this event already.", 1 ], [ flash[:alert], @repeat.deliveries.count ]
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
