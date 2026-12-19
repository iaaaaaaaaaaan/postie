require "test_helper"
require "test_helpers/delivery_test_helper"

class WireControllerTest < ActionDispatch::IntegrationTest
  include DeliveryTestHelper

  setup do
    sign_in_as users(:one)
    Event.delete_all
    @github, @shop = sources(:github), sources(:shop)
  end

  test "without a source, the wire asks for the name of one" do
    Source.delete_all

    get root_path

    assert_select "h1", "Name a source to get its URL"
    assert_select "form[action='#{sources_path}'] input[name='source[name]']"
    assert_select ".shell-place", /No source yet/
  end

  test "without an event, the wire has the URL of a source and a way to try it" do
    get root_path

    assert_select "h1", "Send a webhook here"
    assert_equal hook_url(@github.token), css_select(".code-block code").first.text
    assert_match "curl -X POST '#{hook_url(@github.token)}'", css_select(".code-block code").last.text
  end

  test "a line says what the event was, where it came from and what became of it" do
    freeze_time
    eng, deploys = connect(@github, "eng"), connect(@github, "deploys")
    body = { action: "opened", pull_request: { title: "<b>Retry</b>" } }.to_json
    name = "pull_request · opened"
    skipped = receive_event(@github, { eng => :skipped }, at: "2026-12-11 12:00:01 UTC")
    event = receive_event(@github, { eng => :delivered, deploys => :retrying }, body:, name:)
    failed = receive_event(@github, { eng => :queued, deploys => :failed }, body:, name:)
    failed.deliveries.last.update!(last_error: "postie gave up.")

    get root_path

    clock = Time.current.utc.strftime("%T")
    assert_equal [
      [ event_path(failed), clock, "github pull_request · opened <b>Retry</b>", [ "eng Queued", "deploys Failed postie gave up · 404 no_service" ] ],
      [ event_path(event), clock, "github pull_request · opened <b>Retry</b>", [ "eng Delivered", "deploys Retrying again in 5 min" ] ],
      [ event_path(skipped), "12:00:01", "github event", [ "eng Skipped" ] ]
    ], lines
    assert_select ".lines-day", "Dec 11"
    assert_equal [ "Failed", "Retrying", "Skipped" ], css_select(".line-bead svg").pluck("aria-label")
  end

  test "a line of an event that went nowhere says why" do
    receive_event(@github)
    receive_event(@shop)
    connect(@shop)

    get root_path

    assert_equal [ [ "Arrived before its connection" ], [ "Not connected" ] ], lines.map(&:last)
    assert_select ".wire-note", count: 1, text: /github sends events that go nowhere yet/
  end

  test "a line of an event that was refused first says so" do
    receive_event(@github, at: 5.minutes.ago, refused_at: 3.hours.ago)

    get root_path

    assert_select ".line-note", "Let in, sent 3 h ago"
  end

  test "a line tells a repeat, and what came by an old URL or secret, from the others" do
    eng = connect(@github, "eng")
    receive_event(@github, { eng => :delivered }, sender_id: "1", old_url_id: 1, old_secret_id: 2)
    repeat = receive_event(@github, sender_id: "1")
    receive_event(@github, { eng => :delivered }, sender_id: "1").update!(sent_anyway_at: Time.current)

    get root_path

    notes = css_select(".line").first(3).map { |line| [ line.css(".line-note").map(&:text), line.at_css(".line-bead svg")["aria-label"], line.css(".line-end").map { it.text.squish } ] }
    assert_equal [
      [ [ "Repeat, sent anyway" ], "Delivered", [ "eng Delivered" ] ],
      [ [], "Repeat", [ "A repeat, not sent again" ] ],
      [ [ "Old URL", "Old secret" ], "Delivered", [ "eng Delivered" ] ]
    ], notes

    repeat.update!(sent_anyway_at: Time.current)
    get root_path
    assert_select ".line-end", text: "A repeat, not sent again", count: 0
  end

  test "the wire says what postie refused, and leads to it" do
    @github.receive(Webhook.new(body: "note=1"))
    2.times { @shop.receive(Webhook.new(request_method: "GET", body: "")) }
    @shop.refused_requests.first.update!(passes: true)
    refused = [
      [ "2 requests refused at shop, the newest now. 1 can come in now.", source_path(@shop) ],
      [ "1 request refused at github, the newest now. The body is not JSON in UTF-8.", source_path(@github) ]
    ]

    get root_path
    assert_select "h1", "Send a webhook here"
    assert_equal refused, notes

    receive_event(@github, { connect(@github) => :delivered })
    get root_path
    assert_equal refused, notes
  end

  test "a strip says how a connection does, and leads to what needs a person" do
    healthy, failing = connect(@github, "eng"), connect(@shop, "ops")
    event = receive_event(@shop, { failing => :failed }, at: 2.hours.ago)
    2.times { receive_event(@github, { healthy => :delivered }) }

    get root_path

    assert_equal [
      [ event_path(event), "Failing 1 failed shop ops", "0 in the last hour", "Last answer 404 no_service in 81 ms, 2 h ago" ],
      [ edit_connection_path(healthy), "Healthy github eng", "2 in the last hour", nil ]
    ], css_select(".strip").map { |strip| [ strip.at_css("a")["href"], strip.at_css("a").text.squish, strip.at_css(".strip-hour > span").text, strip.at_css(".strip-answer")&.text&.squish ] }
  end

  test "a strip says in words what its connection holds and why, and leads to it" do
    travel_to Time.utc(2026, 12, 19, 14)
    eng = connect(@github, "eng")
    { eng => :queued, connect(@github, "ops") => :delivered }.then { |outcomes| 2.times { receive_event(@github, outcomes) } }
    destination = eng.destination
    head = ->(words) { "#{words} github eng" }

    {
      -> { } => [ "Healthy", nil ],
      -> { destination.update_columns(next_turn_at: 1.second.from_now) } => [ "Waiting 2 held", "2 waiting, sending up to 1 a second." ],
      -> { eng.update!(bundle_over: 3) && eng.deliveries.update_all(bundle_at: Time.utc(2026, 12, 19, 14, 3)) } => [ "Waiting 2 held", "2 waiting, to go as one message at 14:03 UTC." ],
      -> { destination.update_columns(health: "throttled", next_turn_at: 17.minutes.from_now) } => [ "Waiting 2 held", "eng asked postie to wait. 2 waiting, sending again in 17 minutes." ],
      -> { destination.update_columns(health: "down", failing_since: Time.utc(2026, 12, 19, 9), last_answer: "503 Service Unavailable") } =>
        [ "Retrying 2 held", "eng down since 09:00 UTC. Holding 2. Trying the oldest every 5 minutes. Last answer 503 Service Unavailable." ],
      -> { destination.update_columns(health: "catching_up") } => [ "Catching up 2 held", "eng answers again. Sending the 2 held, oldest first, up to 1 a second." ],
      -> { eng.pause } => [ "Paused 2 held", "2 deliveries wait here, and new events join them." ],
      -> { Delivery.where(connection: eng).delete_all } => [ "Paused", "New events wait here until you resume." ]
    }.each do |change, (health, words)|
      change.call
      get root_path

      strip = css_select(".strip").find { it.text.include?("eng") }
      assert_equal [ edit_connection_path(eng), head.(health), words ], [ strip.at_css("a")["href"], strip.at_css("a").text.squish, strip.at_css(".strip-answer")&.text&.squish ]
    end
  end

  test "a strip of a connection that failed and is paused says both" do
    eng = connect(@github, "eng")
    event = receive_event(@github, { eng => :failed }, at: 2.hours.ago)
    receive_event(@github, { eng => :queued })
    eng.pause

    get root_path

    assert_select ".strip-link[href='#{event_path(event)}']", /Failing\s+1 failed/
    assert_equal [ "Last answer 404 no_service in 81 ms, 2 h ago", "Paused: 1 delivery waits here, and new events join it." ], css_select(".strip-answer").map { it.text.squish }
  end

  test "a line says why its event waits, and that it went out with others" do
    travel_to Time.utc(2026, 12, 19, 14)
    eng = connect(@github, "eng")
    eng.update!(bundle_over: 3)
    queued, retrying = receive_event(@github, { eng => :queued }), receive_event(@github, { eng => :retrying })
    destination = eng.destination

    {
      -> { } => [ "eng Queued", "eng Retrying again in 5 min" ],
      -> { Delivery.update_all(next_attempt_at: Time.current) } => [ "eng Queued", "eng Retrying trying now" ],
      -> { destination.update_columns(next_turn_at: 1.second.from_now) } => [ "eng Queued waits its turn, up to 1 a second", "eng Retrying waits its turn, up to 1 a second" ],
      -> { Delivery.update_all(next_attempt_at: Time.utc(2026, 12, 19, 14, 3), bundle_at: Time.utc(2026, 12, 19, 14, 3)) } =>
        [ "eng Queued goes out at 14:03 UTC with its burst", "eng Retrying goes out at 14:03 UTC with its burst" ],
      -> { destination.update_columns(health: "throttled", next_turn_at: Time.utc(2026, 12, 19, 14, 17)) } => [ "eng Queued asked postie to wait until 14:17 UTC", "eng Retrying asked postie to wait until 14:17 UTC" ],
      -> { destination.update_columns(health: "down", failing_since: Time.utc(2026, 12, 19, 9)) } => [ "eng Queued down since 09:00 UTC", "eng Retrying down since 09:00 UTC" ],
      -> { destination.update_columns(health: "catching_up") && Delivery.update_all(next_attempt_at: Time.current) } => [ "eng Queued waits its turn, up to 1 a second", "eng Retrying waits its turn, up to 1 a second" ],
      -> { eng.pause } => [ "eng Paused", "eng Paused" ],
      -> { Delivery.update_all(status: "delivered") } => [ "eng Delivered in one message with others", "eng Delivered in one message with others" ]
    }.each do |change, words|
      change.call
      get root_path

      assert_equal({ event_path(queued) => words.first, event_path(retrying) => words.last }, lines.to_h { |href, *, ends| [ href, ends.sole ] })
    end
  end

  test "the wire asks the database as often for 5 connections that hold a burst as for 1" do
    one, five = [ 1, 4 ].map do |count|
      Array.new(count) { |number| connect(@github, "channel #{number}") }.each do |connection|
        connection.update!(bundle_over: 3)
        receive_event(@github, { connection => :queued }).deliveries.sole.update!(bundle_at: 1.minute.from_now)
      end
      get root_path

      queries = 0
      ActiveSupport::Notifications.subscribed(->(*) { queries += 1 }, "sql.active_record") { get root_path }
      queries
    end

    assert_select ".strip-answer", text: /1 waiting, to go as one message/, count: 5
    assert_equal one, five
  end

  test "the navigation says that a connection is paused" do
    connect(@github)
    connect(@shop).pause

    get users_path

    assert_select ".shell-place", /Connections\s+Connect\s+1 of 2 paused/
    assert_select ".shell-place-dot", false
  end

  test "a strip of a transform that stopped says so" do
    connection = connect(@github)
    receive_event(@github, { connection => :queued }).deliveries.sole.tap { it.update!(status: :failed, last_error: "The transform stopped: no text.") }.find_cause

    get root_path

    assert_select ".strip-answer", "The transform stopped: no text."
  end

  test "a line says in one sentence why there was no answer" do
    errors = [ "The endpoint did not answer in time.", "The request to 10.0.0.9 failed. Failed to open TCP connection to 10.0.0.9:443 (Connection refused)" ]
    errors.each do |error|
      delivery = receive_event(@github, { connect(@github, "eng") => :queued }).deliveries.sole
      delivery.attempts.create!(sent_at: 1.minute.ago, duration: 10, request_body: "{}", error:)
      delivery.update!(status: :failed, last_error: "postie gave up.")
    end

    get root_path

    assert_equal [ "postie gave up · The request to 10.0.0.9 failed", "postie gave up · The endpoint did not answer in time" ], css_select(".line-end-why").map(&:text)
  end

  test "an answer that starts with its own code says it once" do
    delivery = receive_event(@github, { connect(@github) => :failed }).deliveries.sole
    { 451 => "451 4.7.1 Come back later", 404 => "404 page not found\n" }.each do |response_code, response_body|
      delivery.attempts.create!(sent_at: Time.current, duration: 10, request_body: "{}", response_code:, response_body:)

      get root_path

      assert_select ".strip-answer strong", response_body.chomp
      assert_select ".line-end-why", response_body.chomp
    end
  end

  test "a strip says why there was no answer" do
    delivery = receive_event(@github, { connect(@github) => :retrying }).deliveries.sole
    delivery.attempts.create!(sent_at: 8.seconds.ago, duration: 10_000, request_body: "{}", error: "The endpoint did not answer in time.")

    get root_path

    assert_equal "The endpoint did not answer in time. Tried 8 s ago.", css_select(".strip-answer").text.squish
  end

  test "six strips are on the wire, and the rest is a click away" do
    failing, *, busy = Array.new(8) { |number| connect(@github, "channel #{number}") }
    receive_event(@github, { failing => :failed })
    Array.new(5) { |number| connect(@shop, "a#{number}") }.each { |connection| receive_event(@shop, { connection => :failed }) }
    4.times { receive_event(@github, { busy => :delivered }) }

    get root_path

    assert_select ".strip", 6
    assert_equal [ "20.0" ], css_select(".hour-bar-troubled").pluck("height").uniq
    assert_select ".strips a[href='#{connections_path}']", "7 more in Connections"
  end

  test "the page of someone who reads it still ends with its last line" do
    Event.insert_all!(Array.new(60) { { source_id: @github.id, headers: {}, body: "1" } })
    last = Event.order(:id).ids[4]

    get root_path(last:)

    lines = css_select(".line").pluck("id")
    assert_equal [ 56, "line_event_#{last}" ], [ lines.size, lines.last ]
  end

  test "the filters keep each other, and start again from the newest" do
    receive_event(@github)

    get root_path(source_id: @github.id, find: "a", range: "day", limit: 100)

    assert_select "form[action='/'][method=get]" do
      chips = css_select(".chip").to_h { |chip| [ chip.text.squish, chip.at("input").then { [ it["name"], it["value"], it["checked"] ] } ] }
      assert_equal [ "source_id", "", nil ], chips["All sources 1"]
      assert_equal [ "source_id", @github.id.to_s, "checked" ], chips["github 1"]
      assert_equal [ "attention", "1", nil ], chips["Needs attention"]
      assert_select "input[name=find][value=a]"
      assert_select "select[name=range] option[selected]", "Last day"
      assert_select "input[type=hidden], input[name=limit], input[name=before]", 0
    end
  end

  {
    { find: "<b>" } => [ "No event here has “<b>”.", "Clear the search", {} ],
    { find: "x", range: "hour" } => [ "No event here has “x” in this time.", "Clear the search", { range: "hour" } ],
    { range: "hour" } => [ "No event in this time.", "Any time", {} ],
    { attention: 1 } => [ "Nothing needs you.", "Show every event", {} ]
  }.each do |filters, (title, action, others)|
    test "an empty wire with #{filters.keys.to_sentence} says why, and leads out" do
      receive_event(@github, at: 2.days.ago)

      get root_path(filters)

      assert_select ".empty-state-title", title
      assert_equal [ [ action, root_path(others) ] ], css_select(".empty-state a").map { [ it.text, it["href"] ] }
    end
  end

  test "an empty wire of one source leads to its URL" do
    receive_event(@github)

    get root_path(source_id: @shop.id)

    assert_select ".empty-state a[href='#{source_path(@shop)}']", "See its URL"
  end

  test "the wire filters only by a source that exists" do
    get root_path(source_id: 0)
    assert_response :not_found

    get root_path(source_id: [ @github.id ])
    assert_response :bad_request
  end

  test "a wire with odd filters is the whole wire" do
    event = receive_event(@github)

    get root_path(find: [ "a" ], range: { a: 1 }, before: "x", limit: "-1")

    assert_equal [ event_path(event) ], lines.map(&:first)
  end

  test "the navigation says what is happening in each place" do
    connection = connect(@github)
    receive_event(@github, { connection => :failed })

    get users_path

    assert_equal [
      [ root_path, "The wire Wire 1 in the last hour" ], [ connections_path, "Connections Connect 1 of 1 failing" ], [ destinations_path, "Destinations Targets 2 destinations" ],
      [ sources_path, "Sources Sources shop goes nowhere yet" ], [ users_path, "Users Users 3 people" ], [ account_path, "Your account Account one@example.com" ]
    ], css_select(".shell-place").map { [ it["href"], it.text.squish ] }
    assert_select ".shell-place[aria-current=page]", count: 1, text: /Users/
    assert_equal [ [ root_path(attention: 1), "1 failed Show them" ] ], css_select(".shell-alarm").map { [ it["href"], it.text.squish ] }
    assert_select ".shell-need[href='#{root_path(anchor: "cause_#{Cause.sole.id}")}']", /deploys\s+1 failed/
  end

  test "the navigation has no alarm while nothing needs a person" do
    receive_event(@github, { connect(@github) => :delivered })

    get root_path

    assert_select ".shell-alarm, .shell-need, .shell-place-dot", false
    assert_select ".shell-place", /1 connection, no trouble/
  end

  test "an event is at home on the wire" do
    get event_path(receive_event(@github))

    assert_select ".shell-place[aria-current=page]", count: 1, text: /The wire/
  end

  private
    def notes
      css_select(".wire-note").map { [ it.at_css("p").text.squish, it.at_css("a")["href"] ] }
    end

    def lines
      css_select(".line").map { |line| [ line.at_css("a")["href"], line.at_css("time").text, line.at_css(".line-words").text.squish, line.css(".line-end").map { it.text.squish } ] }
    end
end
