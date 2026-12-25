require "test_helper"
require "test_helpers/delivery_test_helper"

class ConnectionsControllerTest < ActionDispatch::IntegrationTest
  include DeliveryTestHelper

  setup do
    sign_in_as users(:one)
    @source, @destination = sources(:github), destinations(:deploys)
    @connection = Connection.create!(source: @source, destination: @destination, transform: sending("Hello"))
  end

  test "index links to every connection, by name" do
    alerts = Destination::Slack.create!(name: "alerts", webhook_url: "http://127.0.0.1:9/alerts")
    shop = Connection.create!(source: sources(:shop), destination: alerts, transform: sending("Hello"))
    github = Connection.create!(source: @source, destination: alerts, transform: sending("Hello"))

    get connections_path

    assert_equal [ [ "github to alerts", edit_connection_path(github) ], [ "github to deploys", edit_connection_path(@connection) ], [ "shop to alerts", edit_connection_path(shop) ] ],
      css_select(".list-title a").map { |link| [ link.text, link["href"] ] }
    assert_select ".empty-state", false
    assert_select "nav [aria-current=page]", /Connections/
  end

  {
    "paused" => [ -> { pause }, 0, "Paused", "New events wait here until you resume, each for up to 90 days.", "Resume" ],
    "paused with deliveries" => [ -> { pause }, 3, "Paused · 3 held", "3 deliveries wait here, and new events join them, each for up to 90 days.", "Resume and send 3" ],
    "down" => [ -> { destination.update!(health: "down", failing_since: Time.utc(2026, 12, 19, 9), last_answer: "503 Service Unavailable") }, 36, "Retrying · 36 held",
      "deploys down since 09:00 UTC. Trying the oldest every 5 minutes. Last answer 503 Service Unavailable.", "Pause" ],
    "down since the day before" => [ -> { destination.update!(health: "down", failing_since: Time.utc(2026, 12, 18, 21), last_answer: "Slack did not answer in time.") }, 0, "Retrying",
      "deploys down since 18 Dec 21:00 UTC. The next event tries it. Last answer Slack did not answer in time.", "Pause" ],
    "throttled" => [ -> { destination.update!(health: "throttled", next_turn_at: 2.minutes.from_now) }, 2, "Waiting · 2 held", "deploys asked postie to wait. 2 waiting, sending again in 2 minutes.", "Pause" ],
    "catching up" => [ -> { destination.update!(health: "catching_up", next_turn_at: Time.current) }, 2, "Catching up · 2 held", "deploys answers again. Sending the 2 held, oldest first, up to 1 a second.", "Pause" ],
    "in line" => [ -> { destination.update!(next_turn_at: Time.current) }, 12, "Waiting · 12 held", "12 waiting, sending up to 1 a second.", "Pause" ],
    "in line for a slow destination" => [ -> { update!(destination: Destination::Telegram.create!(name: "ops", bot_token: "1:#{"a" * 35}", chat_id: "-1")) }, 12, "Waiting · 12 held", "12 waiting, sending up to 20 a minute.", "Pause" ],
    "waiting for another try" => [ -> { tried(1) && destination.update!(failing_since: Time.current, last_answer: "500 Internal Server Error") }, 1, "Retrying · 1 held",
      "1 waiting for another try. Last answer 500 Internal Server Error.", "Pause" ],
    "waiting for another try, next to events on their way" => [ -> { tried(2) }, 3, "Retrying · 3 held", "2 waiting for another try.", "Pause" ],
    "in line with one that waits for another try" => [ -> { tried(1) && destination.update!(next_turn_at: Time.current) }, 12, "Retrying · 12 held", "12 waiting, sending up to 1 a second.", "Pause" ],
    "gathering a bundle" => [ -> { update!(bundle_over: 3) && deliveries.update_all(bundle_at: Time.utc(2026, 12, 19, 14, 3)) }, 35, "Waiting · 35 held", "35 waiting, to go as one message at 14:03 UTC.", "Pause" ],
    "gathering a bundle that has one event so far" => [ -> { update!(bundle_over: 3) && deliveries.update_all(bundle_at: Time.utc(2026, 12, 19, 14, 3)) }, 1, "Waiting · 1 held", "1 waiting, to go as one message at 14:03 UTC.", "Pause" ],
    "gathering no more since a person switched bursts off" => [ -> { deliveries.update_all(bundle_at: Time.utc(2026, 12, 19, 14, 3)) }, 2, "Waiting · 2 held", "2 waiting, to go at 14:03 UTC.", "Pause" ]
  }.each do |state, (change, held, label, words, button)|
    test "the list and the page of a connection say that it is #{state}, and why, and the wire has the same word" do
      travel_to Time.utc(2026, 12, 19, 14)
      receive_event(sources(:shop), { connect(sources(:shop), "ops") => :delivered }) # past the first message, whose guide would speak for this one
      held.times { @source.events.create!(headers: {}, body: "{}") }
      @connection.define_singleton_method(:tried) { |count| deliveries.first(count).each { it.attempts.create!(sent_at: Time.current, duration: 80, request_body: "{}", response_code: 500) } }
      @connection.instance_exec(&change)

      { connections_path => ".list-item", edit_connection_path(@connection) => "turbo-frame" }.each do |path, place|
        get path

        assert_select "#{place} .badge", label
        assert_select "#{place} p", /\A\s*#{Regexp.escape words}/
        assert_select "#{place} button", place == ".list-item" && button == "Pause" ? false : button
      end

      get root_path
      assert_select ".panel .badge, .healthy .badge", label
    end
  end

  test "the page of a connection has its name, and says how it is only when something is wrong" do
    get edit_connection_path(@connection)
    assert_select "title", "github to deploys · Postie"
    assert_select "h1", "github to deploys"
    assert_select ".page-header .badge, .page-header-words", false

    @connection.pause
    patch connection_path(@connection), params: { connection: { source_id: sources(:shop).id, transform: "{}" } }
    assert_response :unprocessable_content
    assert_select "title", "github to deploys · Postie"
    assert_select "h1", "github to deploys", "what postie refused is not its name"
    assert_select ".page-header .badge", "Paused"
  end

  test "the page of a connection says what Pause does before a person presses it, over a button and in the menu of a phone" do
    hint = "Pause holds new events here until you resume, each for up to 90 days. None is lost before that."
    get edit_connection_path(@connection)
    assert_select "#pause-hint, .menu-hint", text: hint, count: 2
    assert_select "button[aria-describedby=pause-hint]", text: "Pause", count: 2

    @connection.pause
    get edit_connection_path(@connection)
    assert_select "#pause-hint, .menu-hint", false
  end

  test "a phone opens a connection at its message, a new one at its source, and a refused one at what is wrong" do
    pane = -> { css_select(".editor").sole["data-pane"].tap { |shown| assert_select "[role=tab][aria-selected=true]", text: { "input" => "Input", "flow" => "Transform", "output" => "Output" }[shown], count: 1 } }

    get edit_connection_path(@connection)
    assert_equal "flow", pane.call
    get new_connection_path
    assert_equal "input", pane.call

    { { source_id: 0 } => "input", { destination_id: 0 } => "output", { transform: "{}" } => "flow" }.each do |wrong, shown|
      post connections_path, params: { connection: { source_id: @source.id, destination_id: @destination.id, transform: sending("Hello").to_json, **wrong } }
      assert_response :unprocessable_content
      assert_equal shown, pane.call
    end
  end

  test "a connection whose events go out as they come needs no words and no button in the list" do
    2.times { @source.events.create!(headers: {}, body: "{}") }

    get connections_path

    assert_select ".list-item .badge, .list-item p, .list-item button", false
  end

  test "a connection whose deliveries failed says so in the list and on its page, and leads to the row of its cause" do
    beside = Connection.create!(source: sources(:shop), destination: @destination, transform: sending("Hello"))
    events = 2.times.map { receive_event(@source, { @connection => :failed }) }
    receive_event(@source, { @connection => :delivered })
    row = root_path(cause_id: Cause.sole, anchor: "cause_#{Cause.sole.id}")

    { connections_path => "#row_connection_#{@connection.id}", edit_connection_path(@connection) => "turbo-frame" }.each do |path, place|
      get path

      assert_select "#{place} .badge.tone-danger", "Failing · 2 failed"
      assert_select "#{place} p", /\A\s*deploys does not take what postie sends\./
      assert_select "#{place} p a[data-turbo-frame=_top][href=?]", row, "deploys does not take what postie sends"
    end

    get connections_path
    assert_select "#row_connection_#{beside.id} .badge", false, "nothing of this one failed, though its destination is the same"

    get row
    assert_select "#cause_#{Cause.sole.id} button", "Send all 2 again"
    assert_equal events.reverse.map { event_path(it) }, css_select(".line-link").pluck("href")

    post cause_dismissal_path(Cause.sole), params: { failed_until: Time.current.iso8601(6) }
    get connections_path
    assert_select ".list-item .badge, .list-item p", false
    assert_select ".shell-place", /2 connections, no trouble/
  end

  {
    "waits for a person who paused it" => [ -> { pause }, "deploys does not take what postie sends. Paused: 1 delivery waits here, and new events join it, each for up to 90 days." ],
    "waits for a destination that is down" => [ -> { destination.update!(health: "down", failing_since: Time.utc(2026, 12, 19, 9)) },
      "deploys does not take what postie sends. Retrying: deploys down since 09:00 UTC. Holding 1. Trying the oldest every 5 minutes." ],
    "waits for another try" => [ -> { }, "deploys does not take what postie sends. Retrying: 1 waiting for another try." ],
    "failed for another cause" => [ -> { deliveries.pending.sole.tap { it.update!(status: "failed", cause: Cause.behind(:message, self)) } },
      "deploys does not take what postie sends. github to deploys cannot send some events." ]
  }.each do |state, (change, words)|
    test "a connection says that a delivery failed first, and then that another #{state}" do
      travel_to Time.utc(2026, 12, 19, 14)
      %i[ failed retrying ].each { |outcome| receive_event(@source, { @connection => outcome }) }
      @connection.instance_exec(&change)

      { connections_path => ".list-item", edit_connection_path(@connection) => "turbo-frame" }.each do |path, place|
        get path
        assert_select "#{place} .badge", "Failing · #{@connection.deliveries.failed.count} failed"
        assert_select "#{place} p", /\A\s*#{Regexp.escape words}/
      end
    end
  end

  test "a connection to a destination that is still down says so after a person let go of what failed, and so does the navigation" do
    receive_event(@source, { @connection => :failed })
    @destination.update!(health: "down", failing_since: 4.days.ago)
    Delivery.failed.dismiss(by: users(:one))

    get connections_path
    assert_select ".list-item .badge", "Retrying"
    assert_select ".shell-alarm", /1\s+down/

    @connection.pause
    get connections_path
    assert_select ".list-item .badge", "Paused"
    assert_select ".shell-place", /1 of 1 paused/
  end

  test "a connection whose message misses a field says so in the list, and in the navigation" do
    lost = { "body.sender" => :missed, "body.sender.login" => :missed, "body.number" => :settled }.map { |path, standing| lose(@connection, path, standing:) }

    get connections_path
    assert_select ".list-item .badge.tone-warning", "1 field gone"
    assert_select ".list-item p", "A field is missing from the events of github."
    assert_select ".list-item p a[data-turbo-frame=_top][href=?]", edit_connection_path(@connection)
    assert_select ".shell-alarm", /1\s+field gone/

    @connection.pause
    get connections_path
    assert_select ".list-item .badge", "Paused"
    assert_select ".list-item p", /each for up to 90 days\. A field is missing from the events of github\./

    @connection.resume
    lost.each(&:settled!)
    get connections_path
    assert_select ".list-item .badge, .list-item p", false
  end

  test "the rows and the navigation tell of the same moment, also when a delivery fails while the page is made" do
    late = ->(*, payload) { receive_event(@source, { @connection => :failed }) if payload[:identifier].end_with?("ui/_list_item.html.erb") }

    ActiveSupport::Notifications.subscribed(late, "render_partial.action_view") { get connections_path }
    assert_equal 1, Delivery.failed.count
    assert_select ".list-item .badge, .shell-alarm", false
    assert_select ".shell-place", /1 connection, no trouble/

    get connections_path
    assert_select ".list-item .badge", "Failing · 1 failed"
    assert_select ".shell-alarm", /1\s+failed/
  end

  test "the list reads what failed, and which fields are gone, at once for all connections" do
    one, five = [ 1, 4 ].map do |count|
      Array.new(count) { |number| connect(@source, "channel #{number}") }.each do |connection|
        receive_event(@source, { connection => :failed })
        lose(connection, "body.number")
      end
      get connections_path

      queries_of { get connections_path }
    end

    assert_select ".list-item .badge", text: "Failing · 1 failed", count: 5
    assert_select ".list-item p a[href*=cause_id]", count: 5
    assert_equal one, five
  end

  test "without a connection, the list and the form say what is there, and lead to the one thing that is missing" do
    Connection.delete_all
    { [ true, true ] => [ "You have both.", "New connection", new_connection_path ],
      [ true, false ] => [ "You have a source.", "New destination", new_destination_path ],
      [ false, true ] => [ "You have a destination.", "New source", new_source_path ],
      [ false, false ] => [ "First comes a source", "New source", new_source_path ] }.each do |(source, destination), (says, label, path)|
      with_only(source:, destination:) do
        [ connections_path, *(new_connection_path unless source && destination) ].each do |page|
          get page

          assert_select "h1", "Connect a source to a destination"
          assert_select ".empty-state-body", /\A#{says}/
          assert_equal [ [ label, path ] ], css_select("main .button").map { [ it.text, it["href"] ] }
        end
      end
    end
  end

  test "a source or a destination that is about to go is nothing to connect" do
    Connection.find_each(&:destroy!)
    @destination.delete_later
    get connections_path

    assert_select "main .button", "New destination"
    assert_select ".empty-state a[href=?]", changes_path(at: "connection"), "Changes"

    Source.find_each(&:delete_later)
    get connections_path
    assert_select "main .button", "New source"
  end

  test "new offers every source and destination, and a flow that works" do
    get new_connection_path

    assert_equal [ [ "github", @source.id.to_s ], [ "shop", sources(:shop).id.to_s ] ], options_of("#connection_source_id")
    assert_equal [ [ "deploys", @destination.id.to_s ] ], options_of("#connection_destination_id")
    assert_nil Transform.validate(transform_in_form, "slack")
    assert_select "turbo-cable-stream-source", false, "what others do changes nothing in a form that a person fills in"
  end

  test "new has the first message for what sent the newest event of the source that it shows" do
    shop = sources(:shop)
    get new_connection_path(source_id: shop)
    assert_equal Transform.starter("slack"), transform_in_form, "shop has no event, so its message is for any"

    { { object: "event", type: "invoice.paid", id: "evt_1" } => "Stripe invoice.paid · evt_1", { monitor: "api", status: "down" } => "api is down" }.each do |payload, text|
      event = shop.receive(Webhook.new(body: payload.to_json))
      get new_connection_path(source_id: shop)
      assert_equal text, first_message(event)
    end

    # The form shows the first source in place of one that is about to go.
    event = Source.create!(name: "a first one").receive(Webhook.new(body: { object: "event", type: "refund.created", id: "evt_2" }.to_json))
    shop.delete_later
    get new_connection_path(source_id: shop)
    assert_equal "Stripe refund.created · evt_2", first_message(event)
  end

  test "new offers nothing that is about to be deleted, because a connection to it would be refused" do
    sources(:shop).delete_later
    Destination::Slack.create!(name: "alerts", webhook_url: "http://127.0.0.1:9/b").delete_later
    get new_connection_path

    assert_equal [ [ "github", @source.id.to_s ] ], options_of("#connection_source_id")
    assert_equal [ [ "deploys", @destination.id.to_s ] ], options_of("#connection_destination_id")
  end

  test "a link to a new connection with what is about to go says why it is not there" do
    sources(:shop).delete_later
    get new_connection_path(source_id: sources(:shop).id, destination_id: @destination.id)

    assert_select ".alert", /shop is about to be deleted, so nothing new connects to it\./
    assert_equal [ [ "github", @source.id.to_s ] ], options_of("#connection_source_id")
  end

  test "create adds a connection" do
    assert_difference -> { Connection.count } => 1 do
      post connections_path, params: { connection: { source_id: sources(:shop).id, destination_id: @destination.id, transform: sending("Paid").to_json } }
    end

    assert_redirected_to root_path, "a first connection leads to the wire, which waits for its message"
    assert_equal "Created shop to deploys.", flash[:notice]
    connection = sources(:shop).connections.sole
    assert_equal [ @destination, sending("Paid") ], [ connection.destination, connection.transform ]
  end

  test "a second press leads on as the first one did, and makes and logs nothing" do
    create = -> { post connections_path, params: { connection: { source_id: sources(:shop).id, destination_id: @destination.id, transform: sending("Paid").to_json } } }
    create.call

    assert_no_difference [ -> { Connection.count }, -> { Change.count } ] do
      create.call
    end
    assert_redirected_to root_path
    assert_equal "Created shop to deploys.", flash[:notice]
  end

  test "create leads back to the wire that waits for a first event" do
    Event.delete_all

    post connections_path, params: { connection: { source_id: sources(:shop).id, destination_id: @destination.id, transform: sending("Paid").to_json } }

    assert_redirected_to root_path
  end

  test "create leads to the other connections once postie has sent a message" do
    receive_event(@source, { @connection => :delivered })

    post connections_path, params: { connection: { source_id: sources(:shop).id, destination_id: @destination.id, transform: sending("Paid").to_json } }

    assert_redirected_to connections_path
  end

  test "update leads to the wire while it waits for a first event or a first message, also for one that did not arrive" do
    [ -> { Event.destroy_all }, -> { receive_event(@source) }, -> { receive_event(@source, { @connection => :failed }) } ].each do |wait|
      wait.call
      patch connection_path(@connection), params: { connection: { source_id: @source.id, destination_id: @destination.id, transform: sending("Paid").to_json } }

      assert_redirected_to root_path
    end
  end

  test "new starts with the ends that a link names" do
    Destination::Slack.create!(name: "alerts", webhook_url: "http://127.0.0.1:9/alerts")

    get new_connection_path(source_id: sources(:shop), destination_id: @destination)
    assert_equal [ "shop", "deploys" ], css_select("option[selected]").map(&:text).first(2)

    get new_connection_path(source_id: "gone", destination_id: "gone")
    assert_equal [ "github", "alerts" ], css_select("option[selected]").map(&:text).first(2)
  end

  test "new says that the two are connected already, and leads to the connections that join them" do
    said = -> do
      get new_connection_path
      css_select("main .alert").filter_map { |alert| [ alert.at_css(".alert-title").text, alert.at_css("a")["href"] ] if alert.at_css("a") }
    end

    assert_equal [ [ "github is already connected to deploys.", edit_connection_path(@connection) ] ], said.call

    other = Connection.create!(source: @source, destination: @destination, transform: sending("Paid"))
    assert_equal [ [ "github is already connected to deploys.", connections_path ] ], said.call

    [ @connection, other ].each(&:delete_later)
    assert_empty said.call
  end

  test "new leads to the connection made last when its address names both of its ends, as after Back" do
    named = { source_id: @source, destination_id: @destination }
    get new_connection_path(named)
    assert_redirected_to edit_connection_path(@connection)

    other = Connection.create!(source: @source, destination: @destination, transform: sending("Paid"))
    get new_connection_path(**named, event_id: 5)
    assert_redirected_to edit_connection_path(other, event_id: 5)

    [ named.slice(:destination_id), named.slice(:source_id), { **named, destination_id: 0 } ].each do |address|
      get new_connection_path(address)
      assert_response :success
    end

    [ @connection, other ].each(&:delete_later)
    get new_connection_path(named)
    assert_response :success
  end

  test "new starts with the source that sent last" do
    receive_event(sources(:shop))

    get new_connection_path

    assert_select "#connection_source_id option[selected]", "shop"
  end

  test "new says what to do with the first message, and then no more" do
    get new_connection_path
    assert_select ".editor-lead", 0

    Connection.delete_all
    get new_connection_path
    assert_select ".editor-lead", /click Send test to see it arrive, and then Create connection/
  end

  # A "<" takes the most room there, and 4 bytes are the longest character.
  test "what a page says about the longest names fits in a cookie" do
    %w[ < 𝄞 ].each do |character|
      [ @source, @destination ].each { it.update!(name: character * Nameable::LONGEST_NAME) }
      patch connection_path(@connection), params: { connection: { transform: sending("Hello").to_json } }

      assert_redirected_to root_path
      follow_redirect!
      assert_select "[role=status]", /Updated #{character}{150} to #{character}{150}\./
    end
  end

  test "create with a flow that has an error" do
    transform = sending("Paid").tap { it["steps"] *= 2 }

    assert_no_difference -> { Connection.count } do
      post connections_path, params: { connection: { source_id: sources(:shop).id, destination_id: @destination.id, transform: transform.to_json } }
    end

    assert_response :unprocessable_content
    assert_select "#connection_transform_error", /Transform is invalid\. A Send ends the run, so no step can follow it\./
    assert_select "#connection_source_id [selected]", "shop"
    assert_equal transform, transform_in_form
  end

  # Any other in its place would be one that nobody chose, and the next press would save it.
  test "a source or a destination that went while a person chose it leaves its list without a choice, and says what became of it" do
    source = Source.create!(name: "orders", kind: "generic")
    destination = Destination::Slack.create!(name: "alerts", webhook_url: "http://127.0.0.1:9/b")
    forms = [ [ :post, connections_path ], [ :patch, connection_path(@connection) ] ]
    refused = lambda do |name, id, words|
      forms.each do |method, path|
        public_send method, path, params: { connection: { source_id: @source.id, destination_id: @destination.id, transform: sending("Hello").to_json, "#{name}_id": id } }

        assert_response :unprocessable_content
        assert_equal [ "Choose a #{name}", "" ], options_of("#connection_#{name}_id").first
        assert_select "#connection_#{name}_id option[selected]", false
        assert_select "#connection_#{name}_id_error", words
        assert_select ".page-header .note", "Choose a #{name}" if method == :post
      end
    end

    [ source, destination ].each(&:delete_later)
    refused.call "source", source.id, "orders is about to be deleted. Choose another source, or take that back first."
    refused.call "destination", destination.id, "alerts is about to be deleted. Choose another destination, or take that back first."
    [ source, destination ].each(&:destroy!)
    refused.call "source", source.id, "orders was deleted. Choose another source."
    refused.call "destination", destination.id, "alerts was deleted. Choose another destination."
    refused.call "source", 0, "This source was deleted. Choose another source."
    refused.call "destination", "", "Choose a destination."
  end

  test "update changes a connection" do
    receive_event(@source, { @connection => :delivered })

    get edit_connection_path(@connection)
    assert_equal sending("Hello"), transform_in_form

    patch connection_path(@connection), params: { connection: { source_id: sources(:shop).id, destination_id: @destination.id, transform: sending("Paid").to_json } }

    assert_redirected_to connections_path
    assert_equal "Updated shop to deploys.", flash[:notice]
    assert_equal [ sources(:shop), sending("Paid") ], @connection.reload.then { [ it.source, it.transform ] }
  end

  test "the editor gets a transform in as many bytes as postie counts" do
    @connection.update!(transform: { mode: "javascript", code: "return null // <b> & on" })
    get edit_connection_path(@connection)

    assert_equal JSON.generate(@connection.reload.transform), css_select("#connection_transform").sole["value"]
  end

  test "update bundles a burst, and stops to" do
    patch connection_path(@connection), params: { connection: { bundle_over: "10", bundle_within: "300" } }
    assert_equal [ 10, 300 ], @connection.reload.values_at(:bundle_over, :bundle_within)

    get edit_connection_path(@connection)
    assert_select "input[role=switch][checked]"
    assert_select "#connection_bundle_over [selected]", "10"
    assert_select "#connection_bundle_within [selected]", "5 minutes"

    patch connection_path(@connection), params: { connection: { bundle_over: "" } }
    assert_nil @connection.reload.bundle_over

    get edit_connection_path(@connection)
    assert_select "input[role=switch][checked]", false
    assert_select "#connection_bundle_over[disabled] [selected]", "5"
  end

  test "destroy deletes one connection, and neither of its ends" do
    other = Connection.create!(source: @source, destination: @destination, transform: sending("Hello"))

    delete connection_path(@connection)

    assert_redirected_to connections_path
    assert_equal "Deleting github to deploys.", flash[:notice]
    assert_equal 2, Connection.count

    travel 31.seconds
    perform_enqueued_jobs
    assert_equal [ [ other ], 2, 1 ], [ Connection.all, Source.count, Destination.count ]
  end

  private
    def with_only(source:, destination:)
      ActiveRecord::Base.transaction(requires_new: true) do
        Source.delete_all unless source
        Destination.delete_all unless destination
        yield
        raise ActiveRecord::Rollback
      end
    end

    def transform_in_form
      JSON.parse(css_select("#connection_transform").sole["value"])
    end

    def first_message(event)
      Transform.run(transform_in_form, event.envelope, "slack").payload["text"]
    end

    def options_of(select)
      css_select("#{select} option").map { |option| [ option.text, option["value"] ] }
    end
end
