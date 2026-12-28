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
    post event_release_path(@original), headers: { "Referer" => "http://#{host}#{wire_path}" }
    assert_redirected_to wire_path
    assert_equal "github has no connection that can send it.", flash[:alert]

    Connection.create!(source: @source, destination: destinations(:deploys), transform: sending("Hello"))
    get event_path(@original)
    assert_select ".list-item", /Not sent\s+Arrived before its connection/
    connect.delete_later
    press "Send it now"
    assert_redirected_to @original
    assert_equal "Sent event #{@original.id} to 1 connection.", flash[:notice]

    post event_release_path(@original)
    assert_equal "postie sent this event already.", flash[:alert]
    assert_equal [ @original ], Delivery.all.map(&:event)
  end

  test "an event that lost its connection may have arrived, so it goes again only after a question" do
    travel_to Time.utc(2026, 12, 27, 14, 3)
    went = "This event went to a connection at 14:03 UTC. The connection was deleted later, and its deliveries with it."
    slack = ->(name) { Connection.create!(source: @source, destination: Destination::Slack.create!(name:, webhook_url: "http://127.0.0.1:9/a"), transform: sending("Hello")) }
    {
      "the connection" => ->(old) { old.destroy! },
      "the connection, a moment ago" => ->(old) { old.delete_later },
      "its destination" => ->(old) { old.destination.destroy! },
      "the connection, at another source by then" => ->(old) { old.update!(source: sources(:shop)) && old.destroy! }
    }.each do |what, delete|
      old = slack["old"]
      event = @source.receive(Webhook.new(body: "{}"))
      Current.set(actor: users(:one)) { delete[old] }
      get event_path(event)
      assert_select ".list-item", /May have arrived\s+Connection deleted\s+#{Regexp.escape(went)}\s+Once there is another, you can send this event from here\.\s+Send it somewhere\z/, what

      new = slack["new"]
      get event_path(event)
      assert_equal [ "Send it now…" ], css_select(".list-actions button").reject { it.ancestors("dialog").any? }.map { it.text.squish }, what
      assert_select "dialog", /Send it to new\?.*If new has it already, it gets it twice\./m, what
      press "Send it now"
      assert_equal "Sent event #{event.id} to 1 connection.", flash[:notice], what
      assert_equal [ new ], event.deliveries.staying.map(&:connection), what

      Current.set(actor: users(:one)) { new.destroy! }
    end
  end

  test "an event that no connection took says so, whatever became of the connections of its source" do
    moved = connect
    moved.update!(source: sources(:shop))
    event = @source.receive(Webhook.new(body: "{}"))
    remove moved
    assert_unsent event, /Not sent\s+Not connected\s+Nothing takes the events of github yet\./

    late = connect
    assert_unsent event, /Not sent\s+Arrived before its connection\s+A connection sends what comes after it was made\./

    remove late
    assert_unsent event, /Not sent\s+Not connected/
  end

  test "an event of a deleted source goes with it, and has no button" do
    connect
    went = @source.receive(Webhook.new(body: "{}"))
    @source.delete_later

    [ went, @repeat, @original ].each do |event|
      assert_unsent event, /github is deleted, and its events go with it\.\z/
      assert_select ".list-actions", false
    end
  end

  test "an event is not offered to a deleted destination" do
    came_before = @source.receive(Webhook.new(body: "{}"))
    connect
    went = @source.receive(Webhook.new(body: "{}"))
    destinations(:deploys).delete_later
    post event_release_path(went)
    assert_equal "github has no connection that can send it.", flash[:alert]

    travel Deletable::TIME_TO_TAKE_BACK + 1.second
    Delivery.delete_all # The first batches do this while the connection is still there.

    assert_unsent came_before, /Not sent\s+Not connected.*Send it somewhere\z/m
    assert_unsent went, /May have arrived.*Once there is another, you can send this event from here\.\s+Send it somewhere\z/m
    assert_select "dialog", false

    post event_release_path(went)
    assert_equal "github has no connection that can send it.", flash[:alert]
  end

  test "a repeat that a person sent anyway goes again once its connection was deleted" do
    old = connect
    post event_release_path(@repeat)
    remove old
    connect

    get event_path(@repeat)
    assert_select ".list-item", /May have arrived\s+Connection deleted/
    press "Send it now"

    assert_equal "Sent event #{@repeat.id} to 1 connection.", flash[:notice]
    post event_release_path(@repeat)
    assert_equal [ "postie sent this event already.", 1 ], [ flash[:alert], @repeat.deliveries.count ]
  end

  test "a repeat without a connection stays a repeat that was not sent" do
    post event_release_path(@repeat)

    assert_redirected_to @repeat
    assert_equal "github has no connection that can send it.", flash[:alert]
    assert_unsent @repeat, /Not sent\s+Repeat/
  end

  test "a repeat does not link to an event that is gone" do
    @original.destroy!

    get event_path(@repeat)

    assert_select ".list-item", /This repeats event #{@original.id}, which is gone\./
    assert_select "a[href=?]", event_path(@original.id), count: 0
  end

  private
    def connect
      Connection.create!(source: @source, destination: destinations(:deploys), transform: sending("Hello"))
    end

    def remove(connection)
      Current.set(actor: users(:one)) { connection.destroy! }
    end

    def assert_unsent(event, words)
      get event_path(event)

      assert_select "#unsent_event_#{event.id}", words
    end
end
