require "test_helper"
require "test_helpers/delivery_test_helper"

class EventsControllerTest < ActionDispatch::IntegrationTest
  include DeliveryTestHelper

  setup do
    sign_in_as users(:one)
    Event.delete_all
    @source = sources(:github)
  end

  test "show" do
    event = create_event '{"a":"<b>","a":[1]}', headers: { "x-github-event" => "push", "accept" => "*/*" }, created_at: "2026-12-11 12:00:01 UTC"

    get event_path(event)

    assert_equal [ "github", "2026-12-11 12:00:01 UTC", "19 Bytes", "Event #{event.id}" ], facts
    assert_select ".facts a[href=?]", source_path(@source)
    assert_equal [ [ "accept", "*/*" ], [ "x-github-event", "push" ] ], css_select(".attributes-item").map { |item| item.css("dt, dd").map(&:text) }
    assert_equal <<~JSON.chomp, payload
      {
        "a": [
          1
        ]
      }
    JSON
  end

  test "the title of an event is what the wire calls it" do
    {
      { body: { name: "High latency", region: "eu-west-1" }.to_json, name: "High latency" } => "High latency eu-west-1",
      { body: '{"note":"<b>Paid</b>"}' } => "note <b>Paid</b>",
      { body: "{}" } => "Event"
    }.each do |attributes, title|
      get event_path(create_event(**attributes))

      assert_select "h1", title
      assert_select "title", "#{title} · Postie"
    end
  end

  test "the page of an event says that it is a sample" do
    @source.receive(@source.sample(Source::Kind.find("github")))

    get event_path(Event.last)

    assert_equal "A sample", facts.last
  end

  test "the page of an event hears of the wire until the event is settled" do
    event = create_event "{}"
    assert_hears_of projects(:main), event

    connection = Connection.create!(source: @source, destination: destinations(:deploys), transform: sending("Hello"))
    delivery = event.deliveries.create!(connection:)
    assert_hears_of projects(:main), event

    delivery.update!(status: :delivered)
    assert_hears_of event, event
  end

  test "show says how and when the webhook arrived" do
    at = Time.utc(2026, 12, 11, 12, 0, 1, 120_000)
    {
      { query_string: "a=<b>" } => "POST ?a=<b>. Stored at 12:00:01.120.",
      { query_string: "", refused_at: at - 3600, signature_check: "generic" } => "POST, no query. Refused at 11:00:01.120, then let in and stored at 12:00:01.120. The signature matched (Standard Webhooks).",
      { query_string: "", signature_check: "generic", old_secret_id: 1, old_url_id: 2 } => "POST, no query. Stored at 12:00:01.120. The signature matched (Standard Webhooks), made with a secret that was replaced. It came by a URL that was replaced, while that one still worked."
    }.each do |attributes, text|
      get event_path(create_event(created_at: at, **attributes))

      assert_includes css_select("main p").map { |line| line.text.squish }, text
    end
  end

  test "the link to an event that is gone says how long postie keeps one, and leads to the wire" do
    event = create_event created_at: 31.days.ago
    Event.expire

    get event_path(event)

    assert_response :not_found
    assert_select "title", "Event #{event.id} · Postie"
    assert_select "h1", "postie does not have this event"
    assert_select ".empty-state", /It keeps an event for 30 days, or until its source is deleted\./
    assert_select ".empty-state a[href=?]", wire_path, "Back to the wire"

    get event_path(event, format: :json)
    assert_response :not_found
  end

  test "show says how postie read a body that is not JSON, and has the body as it came" do
    {
      { read_as: "form", body: '{"a":["1","2"]}', raw_body: "a=1&a=2" } => [ "It came as form fields. postie read each one into the payload, and a name that came more than once into a list.", "Body", "a=1&a=2" ],
      { read_as: "payload", body: "{}", raw_body: "payload=%7B%7D" } => [ "It came as a form with JSON in its payload field. postie read that JSON.", "Body", "payload=%7B%7D" ],
      { read_as: "text", body: '"<b>"', raw_body: "<b>#{"a" * 10_000}" } => [ "It came as plain text. postie read it as one string.", "Its first 10,000 characters", "<b>#{"a" * 9_997}" ]
    }.each do |attributes, (reading, title, raw_body)|
      get event_path(create_event(**attributes))

      assert_select "main p", reading
      assert_select ".disclosure", 1 do
        assert_select "summary", /The body as it came/
        assert_select "figcaption", /#{title}/
        assert_select "code", raw_body
      end
    end

    get event_path(create_event)
    assert_select ".disclosure", false
  end

  test "show says when a request that a person let in first came" do
    get event_path(create_event(created_at: "2026-12-11 12:00:01 UTC", refused_at: "2026-12-11 09:00:01 UTC"))

    assert_includes facts, "2026-12-11 09:00:01 UTC"
  end

  test "show has the deliveries of the event, with what went wrong" do
    event = create_event
    create_delivery event, :delivered, name: "deploys"
    create_delivery event, :failed, name: "alerts", last_error: "The transform stopped: no text"
    create_delivery event, :failed, name: "billing", last_error: "Slack did not answer in time."
    create_delivery event, :pending, name: "new"

    get event_path(event)

    assert_equal [ "deploys Delivered Send again…", "alerts Failed The transform stopped: no text. Mark as not needed Send again",
      "billing Failed Slack did not answer in time. Mark as not needed Send again", "new Queued See github to new." ], css_select(".list-item").map { |item| item.text.squish }
    assert_equal [ "Send again to alerts" ], css_select(".button-primary").pluck("aria-label"), "the first one that failed leads"
    assert_select ".panel-footer", false
  end

  test "what another try cannot cure is repaired first, in buttons that keep their order, and all else is sent again" do
    ops, ledger = connect(@source, "ops"), connect(@source, "ledger")
    event = receive_event(@source, { ops => :failed, ledger => :failed })
    first, second = event.deliveries.order(:id).to_a
    fail_with = ->(delivery, reason) { delivery.update_columns(cause_id: Cause.behind(reason, reason.in?(%i[ message large ]) ? delivery.connection : delivery.destination).id) }
    get event_path(event)

    assert_equal [ [ "Edit ops", "Send again", "Mark as not needed" ], [ "Edit ops" ] ], [ pressed(first), filled ]
    assert_select ".list-actions a[href=?]", edit_destination_path(ops.destination), "Edit ops"

    ops.destination.update!(webhook_url: "http://127.0.0.1:9/b")
    get event_path(event)
    assert_equal [ [ "Edit ops", "Send again", "Mark as not needed" ], [ "Send again" ] ], [ pressed(first), filled ]

    fail_with[first, :message]
    get event_path(event)
    assert_equal [ [ "Edit the connection", "Send again", "Mark as not needed" ], [ "Edit the connection" ] ], [ pressed(first), filled ]
    assert_select ".list-actions a[href=?]", edit_connection_path(ops, event_id: event.id), "Edit the connection"

    fail_with[first, :outage]
    get event_path(event)
    assert_equal [ [ "Mark as not needed", "Send again" ], [ "Send again" ] ], [ pressed(first), filled ]

    fail_with[first, :large]
    get event_path(event)
    assert_equal [ [ "Mark as not needed", "Send again" ], [ "Edit ledger" ] ], [ pressed(first), filled ], "nothing ends the first, so the second leads"
  end

  test "what failed is first and stays there once it arrived, and what went out once more follows the first" do
    alerts, eng, ops = %w[ alerts eng ops ].map { connect(@source, it) }
    event = receive_event(@source, { alerts => :delivered, eng => :delivered, ops => :failed })
    first, _, failed = event.deliveries.order(:id).to_a
    copy = event.deliveries.create!(connection: alerts, status: "delivered", resend_of: first, resent_at: Time.current, resent_by: users(:one))

    get event_path(event)
    assert_equal [ [ "ops", "Failed" ], [ "alerts", "Delivered" ], [ "alerts", "Delivered" ], [ "eng", "Delivered" ] ], css_select(".list-item").map { |item| item.css(".list-title, .badge").map(&:text) }
    assert_equal [ [], [ "Send again…" ] ], [ first, copy ].map { pressed(it) }

    failed.update!(status: "delivered")
    get event_path(event)
    assert_equal %w[ ops alerts alerts eng ], css_select(".list-title").map(&:text)
  end

  {
    "paused" => [ -> { pause }, "Its connection is paused, so it waits until someone resumes it, or until the event is 30 days old." ],
    "down" => [ -> { destination.update!(health: "down", failing_since: Time.utc(2026, 12, 19, 9)) }, "deploys has been down since 09:00 UTC. postie tries the oldest delivery every 5 minutes, and sends the others once one gets through." ],
    "asked to wait" => [ -> { destination.update!(health: "throttled", next_turn_at: Time.utc(2026, 12, 19, 14, 2)) }, "deploys asked postie to wait until 14:02 UTC." ],
    "catching up" => [ -> { destination.update!(health: "catching_up") }, "deploys answers again. 2 older deliveries go out before this one, up to 1 a second." ],
    "in line" => [ -> { }, "2 older deliveries go out before this one, up to 1 a second." ],
    "third, where two go at once" => [ -> { update!(destination: Destination::Http.create!(name: "deploys", url: "http://127.0.0.1:9/a"), transform: Transform.starter("http")) && destination.update_columns(next_turn_at: nil) }, "2 older deliveries go out before this one." ],
    "second, where two go at once" => [ -> { update!(destination: Destination::Http.create!(name: "deploys", url: "http://127.0.0.1:9/a"), transform: Transform.starter("http")) && destination.update_columns(next_turn_at: nil) && deliveries.order(:id).first.destroy! }, "1 older delivery goes out before this one." ],
    "first in line" => [ -> { deliveries.order(:id).limit(2).each(&:destroy!) }, nil ],
    "waiting for another try" => [ -> { deliveries.update_all(next_attempt_at: Time.utc(2026, 12, 19, 14, 1)) }, "Next try: again in 1 min." ]
  }.each do |state, (change, words)|
    test "show says why a delivery waits that is #{state}, and leads to its connection" do
      travel_to Time.utc(2026, 12, 19, 14)
      connection = Connection.create!(source: sources(:github), destination: destinations(:deploys), transform: sending("Hello"))
      3.times { sources(:github).events.create!(headers: {}, body: "{}") }
      connection.instance_exec(&change)

      get event_path(Event.last)

      assert_select ".list-item p", [ words, "See github to deploys." ].compact.join(" ")
      assert_select ".list-item a[href=?]", edit_connection_path(connection), "github to deploys"
      assert_select ".list-item .badge", state == "paused" ? "Paused" : "Queued"
    end
  end

  test "show says why a delivery was skipped, as postie decided it then, and leads to the event in its connection" do
    connection = Connection.create!(source: @source, destination: destinations(:deploys), transform: skipping("<b>Closed</b>"))
    event = perform_enqueued_jobs { create_event }

    [ connection.transform, skipping("Merged"), sending("Hello") ].each do |transform|
      connection.update!(transform:)

      get event_path(event)

      assert_select ".list-item .badge", "Skipped"
      assert_select ".list-item p", "The <b>Closed</b> case took this event and had no Send, so postie sent nothing. See github to deploys."
      assert_select ".list-item a[href=?]", edit_connection_path(connection, event_id: event.id), "github to deploys"
    end
  end

  test "show has an attempt that was made before postie encrypted what came back" do
    [ "Cannot POST /in/key", "{}", '{"ok":true}', '{"p":"a","h":{}}', "5", "null", "é" ].each do |body|
      event = create_event
      create_delivery event, :failed, [ { request_line: "POST ••••••••", request_headers: {}, response_code: 404 } ]
      line = "POST https://example.com/in/key"
      Attempt.connection.execute(
        ActiveRecord::Base.sanitize_sql([ "UPDATE attempts SET request_line = ?, response_body = ?", line, body ])
      )

      get event_path(event)

      assert_response :success
      assert_equal [ line, body ], css_select(".disclosure code").map(&:text).last(2), body
    end
  end

  test "show has the tries of a delivery, oldest first, with what went out and what came back" do
    event = create_event(created_at: "2026-12-11 12:00:00 UTC")
    create_delivery event, :delivered, [
      { sent_at: "2026-12-11 12:00:01 UTC", duration: 10_020, request_line: "POST ••••••••", request_headers: { "content-type" => "application/json" }, request_body: '{"text":"\u003cb\u003e"}', error: "Slack did not answer <in time>." },
      { sent_at: "2026-12-11 12:01:01 UTC", duration: 999, request_body: "{\"text\":\"a\n[postie kept only the first 16 KB.]", response_code: 503, response_body: "<b>busy</b>\n later" },
      { sent_at: "2026-12-12 12:02:01 UTC", duration: 1000, response_code: 200, response_body: "" },
      { sent_at: "2026-12-12 12:03:01 UTC", duration: 5, error: "The host does not exist." }
    ]

    get event_path(event)

    assert_equal [
      "12:00:01 Slack did not answer <in time>. 10.0 s",
      "12:01:01 Slack answered 503 999 ms",
      "12 Dec 12:02:01 Slack answered 200 1.0 s",
      "12 Dec 12:03:01 The host does not exist. 5 ms"
    ], css_select("summary").map { |summary| summary.text.squish }
    assert_equal [ "2026-12-11T12:00:01Z", "2026-12-11T12:01:01Z", "2026-12-12T12:02:01Z", "2026-12-12T12:03:01Z" ], css_select("summary time").pluck("datetime")
    assert_equal [
      [ [ "Request", "{\n  \"text\": \"<b>\"\n}" ], [ "Request headers", "POST ••••••••\ncontent-type: application/json" ] ],
      [ "It failed on its side.", [ "Request", "{\"text\":\"a\n[postie kept only the first 16 KB.]" ], [ "Response 503 Service Unavailable", "<b>busy</b>\n later" ] ],
      [ [ "Request", "{\n  \"text\": \"Hello\"\n}" ], "The answer was 200 OK, without a body." ],
      [ [ "Request", "{\n  \"text\": \"Hello\"\n}" ] ]
    ], css_select(".disclosure .stack").map { |try| try.element_children.map { |part| part.name == "p" ? part.text : [ part.at_css("figcaption").children.first.text.strip, part.at_css("code").text ] } }
    assert_select ".panel-footer", "postie keeps the last 12 tries of each delivery."
  end

  test "a retry that waits for its own time does not go out before a newer delivery" do
    connection = connect(@source)
    receive_event(@source, { connection => :retrying })
    event = receive_event(@source, { connection => :queued })
    event.deliveries.update_all(next_attempt_at: Time.current)
    connection.destination.update_columns(next_turn_at: 30.seconds.from_now)

    get event_path(event)
    assert_select ".list-item p", "See github to deploys."
  end

  test "what a person sent again stands with its next try, and while it goes, its row has the buttons and the words that it had" do
    travel_to Time.utc(2026, 12, 19, 14, 3)
    event = receive_event(@source, { connect(@source, "ops") => :failed }, at: 1.hour.ago)
    delivery = event.deliveries.sole
    get event_path(event)
    before = pressed(delivery).first(2)

    Delivery.where(id: delivery).send_again(by: users(:one))
    travel 1.second
    get event_path(event)
    assert_equal [ "Edit ops", "Sending…Send again" ], pressed(delivery).first(2)
    assert_equal [ "Edit ops", "Send again" ], before
    assert_select ".list-item > .list-body", false

    delivery.attempts.create!(sent_at: Time.current, duration: 88, request_body: "{}", response_code: 200, response_body: "ok")
    delivery.update!(status: "delivered")
    get event_path(event)
    assert_equal [ "13:03:00 Slack answered 404 81 ms", "14:03:01 Slack answered 200 88 ms sent again by one@example.com" ], css_select(".list-item summary").map { it.text.squish }
    assert_select ".list-item > .list-body", false

    delivery.update!(status: "pending", resent_at: Time.current - 1, next_attempt_at: 1.minute.from_now)
    get event_path(event)
    assert_equal [ [], 1 ], [ pressed(delivery), css_select(".list-item .badge").size ], "that try got an answer, and postie tries again by itself"

    delivery.update!(resent_at: Time.current + 1, next_attempt_at: Time.current)
    delivery.destination.update!(health: "throttled", next_turn_at: Time.utc(2026, 12, 19, 14, 20))
    get event_path(event)
    assert_select ".list-item > .list-body", /\Aone@example\.com sent it again at 14:03 UTC\. ops asked postie to wait until 14:20 UTC\. See /
  end

  test "the tries since a person sent it again stand apart, with who did that, and when, as they had to wait" do
    travel_to Time.utc(2026, 12, 19, 14, 0)
    event = create_event
    create_delivery event, :failed, [ { response_code: 404, response_body: "no_service" } ] * 3
    delivery = event.deliveries.sole
    delivery.update!(cause: Cause.behind(:setup, delivery.destination), resent_at: 1.minute.from_now, resent_by: users(:one))
    [ 3, 4 ].each do |minutes|
      delivery.attempts.create!(
        sent_at: minutes.minutes.from_now, duration: 88, request_body: "{}", response_code: 404, response_body: "no_service"
      )
    end

    get event_path(event)

    assert_equal [
      "2 earlier tries, the same answer",
      *[ "14:00:00 Slack answered 404 212 ms" ] * 3,
      "14:03:00 Slack answered 404 88 ms sent again by one@example.com at 14:01 UTC",
      "14:04:00 Slack answered 404 88 ms"
    ], css_select(".list-details summary").map { |summary| summary.text.squish }
  end

  test "what a person sent again and then let go says who did that, also when its tries say the rest" do
    event = receive_event(@source, { connect(@source, "ops") => :failed }, at: 1.hour.ago)
    delivery = event.deliveries.sole
    Delivery.where(id: delivery).send_again(by: users(:one))
    travel 1.second
    delivery.attempts.create!(
      sent_at: Time.current, duration: 88, request_body: "{}", response_code: 404, response_body: "no_service"
    )
    delivery.reload.update!(status: :failed)
    Delivery.where(id: delivery).dismiss(by: users(:one))

    get event_path(event)

    assert_select ".list-item > .list-body", /one@example\.com marked it as not needed at/
  end

  test "what goes again after no answer came says when, and not yet who sent it, so that its row keeps its height" do
    travel_to Time.utc(2026, 12, 19, 14, 3)
    event = create_event
    create_delivery event, :failed, [ no_answer ], last_error: "postie gave up after 3 days."
    travel 1.minute
    Delivery.where(event:).send_again(by: users(:one))

    get event_path(event)

    assert_select ".list-item > .list-body",
      "Sent again at 14:04 UTC. The message may have arrived in a try that got no answer. If it is sent again, Slack may show it twice."
  end

  test "a delivery whose answer got lost may have arrived, while postie tries again and also after a person sent it again" do
    travel_to Time.utc(2026, 12, 19, 14, 3)
    event = create_event
    create_delivery event, :pending, [ no_answer ], next_attempt_at: 1.minute.from_now
    lost = "The message may have arrived in a try that got no answer. If it is sent again, Slack may show it twice."
    get event_path(event)
    assert_select ".list-item > .list-body", "Next try: again in 1 min. See github to deploys. #{lost}"

    event.deliveries.sole.update!(status: :failed, resent_at: 1.hour.ago, resent_by: users(:one))
    get event_path(event)
    assert_select ".list-item > .list-body", "one@example.com sent it again at 13:03 UTC. #{lost}"

    event.deliveries.sole.update!(status: :delivered)
    get event_path(event)
    assert_select ".list-item > .list-body", "one@example.com sent it again at 13:03 UTC."
  end

  test "a try without an answer that is older than the last 12 is there, and the page says why" do
    event = create_event
    create_delivery event, :failed, [ no_answer, *[ { response_code: 503, response_body: "busy" } ] * 12 ]
    get event_path(event)

    assert_equal "Slack did not answer in time. 212 ms", tries.first
    assert_select ".panel-footer", "postie keeps the last 12 tries of each delivery, and the last one that got no answer."
  end

  test "what went out before its connection moved says where it went, and that it would go to the new place" do
    ops, eng = connect(@source, "#ops"), connect(@source, "#eng")
    event = receive_event(@source, { ops => :failed, eng => :delivered })
    failed, arrived = event.deliveries.order(:id).to_a
    failed.attempts.create!(sent_at: Time.current, duration: 10_000, request_body: "{}", **no_answer)
    [ ops, eng ].each { it.update!(destination: Destination::Http.create!(name: "ledger", url: "http://127.0.0.1:9/a"), transform: Transform.starter("http")) }

    get event_path(event)
    assert_equal [ [ "#ops", "Failed", [ "The message may have arrived at #ops in a try that got no answer." ] ], [ "#eng", "Delivered", [] ] ], deliveries
    assert_equal [ [ "Mark as not needed", "Send to ledger" ], [ "Send to ledger…" ] ], [ failed, arrived ].map { pressed(it) }
    assert_select ".list-actions [aria-label^='Send again']", { count: 0 }, "a screen reader hears where it would go too"
    assert_equal [ "Slack answered 404 81 ms", "Slack did not answer in time. 10.0 s", "Slack answered 200 81 ms" ], tries

    Delivery.where(id: failed).send_again(by: users(:one))
    get event_path(event)
    assert_equal [ "ledger", "Queued" ], deliveries.first.first(2)
    assert_equal [ "Sending…Send to ledger" ], pressed(failed)
    assert_equal [ "Slack answered 404 81 ms at #ops", "Slack did not answer in time. 10.0 s at #ops" ], tries.first(2)

    perform_enqueued_jobs
    get event_path(event)
    assert_equal [ "ledger", "Retrying" ], deliveries.first.first(2)
    assert_match(/\AThe request to the endpoint failed\. .+ ms\z/, tries.third)
  end

  test "what waits while its connection moved says what holds it at the new place, and still leads to what failed at the old one" do
    travel_to Time.utc(2026, 12, 19, 14)
    connection = Connection.create!(source: @source, destination: Destination::Http.create!(name: "ledger", url: "http://127.0.0.1:9/a"), transform: Transform.starter("http"))
    older, delivery = 2.times.map { receive_event(@source, { connection => :failed }).deliveries.sole }
    Delivery.where(id: [ older, delivery ]).send_again(by: users(:one))
    connection.update!(destination: destinations(:deploys), transform: sending("Hello"))
    Destination::Http.update_all(next_turn_at: nil) # nothing is left in the line of the old place
    get event_path(older.event)
    assert_equal [ "Edit ledger", "Sending…Send to deploys" ], pressed(older).first(2)

    {
      {} => "1 older delivery goes out before this one, up to 1 a second.",
      { health: "catching_up" } => "deploys answers again. 1 older delivery goes out before this one, up to 1 a second.",
      { health: "throttled", next_turn_at: Time.utc(2026, 12, 19, 14, 2) } => "deploys asked postie to wait until 14:02 UTC.",
      { health: "down", failing_since: Time.utc(2026, 12, 19, 9) } => "deploys has been down since 09:00 UTC."
    }.each do |change, words|
      connection.destination.update_columns(change) if change.any?
      get event_path(delivery.event)
      assert_includes css_select(".list-item > .list-body").text, words
    end
  end

  test "show has the time of the next try" do
    event = create_event
    create_delivery event, :pending, [ { response_code: 503, response_body: "busy" } ], next_attempt_at: 5.minutes.from_now

    get event_path(event)

    assert_select ".list-item", /deploys\s+Retrying\s+Next try: again in 5 min\. See github to deploys\./
  end

  test "show folds 3 or more tries in a row with the same answer, all but the last" do
    busy = { response_code: 503, response_body: "busy" }
    event = create_event

    {
      [ busy ] * 8 => [ [ "7 earlier tries, the same answer", 7 ], "503" ],
      [ busy ] * 2 => [ "503", "503" ],
      [ *[ busy ] * 3, { **busy, response_body: "down" }, *[ busy ] * 2, { **busy, response_code: 500 } ] => [ [ "2 earlier tries, the same answer", 2 ], "503", "503", "503", "503", "500" ],
      [ *[ { error: "Slack did not answer in time." } ] * 3, { error: "The request to Slack failed." } ] => [ [ "2 earlier tries, the same error", 2 ], "time.", "failed." ],
      [ *[ { **busy, destination: destinations(:deploys) } ] * 3, busy ] => [ [ "2 earlier tries, the same answer at deploys", 2 ], "503", "503" ]
    }.each do |attempts, shown|
      event.deliveries.destroy_all
      create_delivery event, :pending, attempts

      get event_path(event)

      assert_equal shown, css_select(".list-details > .disclosure").map { |disclosure|
        inner = disclosure.css(".disclosure")
        inner.any? ? [ disclosure.at_css("summary").text.squish, inner.size ] : disclosure.at_css("summary span span:first-of-type").text.split.last
      }
    end
  end

  { pending: true, failed: true, delivered: false, skipped: false }.each do |status, open|
    test "show has #{open ? "only the last try" : "no try"} of a #{status} delivery open" do
      event = create_event
      create_delivery event, status, [ { error: "Slack did not answer in time." }, *[ { response_code: 503, response_body: "busy" } ] * 3 ]

      get event_path(event)

      assert_equal [ false, false, false, false, open ], css_select("details").map { |details| details.key?("open") }
    end
  end

  test "show asks the database as often for 3 deliveries as for 1" do
    one, three = [ 1, 3 ].map do |count|
      Connection.destroy_all
      event = create_event
      count.times { create_delivery event, :failed, [ { response_code: 404, response_body: "no_service" } ] * 4 }
      event.deliveries.each { fail_as_postie_does it }
      get event_path(event)

      queries_of { get event_path(event) }
    end

    assert_operator one, :>, 0
    assert_equal one, three
  end

  test "what is deleted while the page of an event is read, with all that is its own, is no error at any moment" do
    setup, credential, message, skipped, queued, arrived = %w[ setup credential message skipped queued arrived ].map { connect(@source, it) }
    event = receive_event(@source, { setup => :failed, skipped => :skipped, queued => :queued, arrived => :delivered })
    { credential => { response_code: 401 }, message => nil }.each do |connection, answer|
      delivery = event.deliveries.create!(connection:, status: :failed)
      delivery.attempts.create!(sent_at: Time.current, duration: 1, request_body: "{}", response_body: "", **answer) if answer
      fail_as_postie_does delivery
    end
    event.deliveries.find_by!(connection: arrived).then { event.deliveries.create!(connection: arrived, resend_of: it, resent_at: Time.current) }

    queries = queries_of { get event_path(event) }
    assert_select "[id^=delivery_].list-item", 7

    [ Source.where(id: @source), Destination.where(id: event.deliveries.map { it.connection.destination_id }), Connection.where(source: @source) ].each do |gone|
      queries.times do |number|
        ActiveRecord::Base.transaction(requires_new: true) do
          before_query(number, -> { delete_for_good(*gone) }) { get event_path(event) }
          assert_includes [ 200, 404 ], response.status, "#{gone.klass} before query #{number}"
          assert_select ".list-title", { text: "Not sent", count: 0 }, "#{gone.klass} before query #{number}"
          raise ActiveRecord::Rollback
        end
      end
    end
  end

  test "show without deliveries says so" do
    get event_path(create_event)

    assert_select ".list-item", /Not sent\s+Not connected\s+Nothing takes the events of github yet\./
    assert_select ".list-item a[href=?]", new_connection_path(source_id: @source), "Send it somewhere"
  end

  test "show has the numbers of a payload as received" do
    get event_path(create_event('{"a":10.00,"b":1e400,"c":12345678901234567890.123}'))

    assert_equal <<~JSON.chomp, payload
      {
        "a": 10.00,
        "b": 1e400,
        "c": 12345678901234567890.123
      }
    JSON
  end

  test "show has an escaped null character and a tag as received" do
    get event_path(create_event('"\u0000<script>"'))

    assert_equal '"\u0000<script>"', payload
  end

  test "show has only the start of a large payload, and says so" do
    commits = Array.new(2000) { { id: "ab" * 20, message: "Say \"hi\" to C:\\", files: [], author: {} } }
    body = { ref: "refs/heads/main", commits: }.to_json
    event = create_event(body)

    get event_path(event)

    shown = payload
    assert_equal JSON.pretty_generate(JSON.parse(body)).first(shown.size), shown
    assert_operator shown.delete(" \n").size, :<=, 128.kilobytes
    assert_select ".panel p", /Here are the first 128 KB of its #{ActiveSupport::NumberHelper.number_to_human_size(body.bytesize)}/
  end

  test "show has the size of the body as it came, and whether its payload is whole from the payload" do
    event = create_event({ text: "\n" * 100.kilobytes }.to_json, raw_body: "\n" * 100.kilobytes, read_as: "text")

    get event_path(event)

    assert_includes facts, "100 KB"
    assert_select ".panel p", /Here are the first 128 KB of its 200 KB/
  end

  test "show cuts a payload of wide characters after as many bytes" do
    event = create_event({ text: "é" * 128.kilobytes }.to_json)

    get event_path(event)

    shown = payload
    assert_in_delta 128.kilobytes, shown.bytesize, 10
    assert_match(/é\z/, shown)
  end

  test "show leads back to the wire that the person came from" do
    event = create_event
    get wire_path(source_id: @source.id, find: "a b")
    wire = request.url

    {
      wire => wire_path(source_id: @source.id, find: "a b", anchor: "events"),
      wire_url => wire_path,
      nil => wire_path,
      "http://evil.example#{wire_path}?find=x" => wire_path,
      users_url(a: 1) => wire_path
    }.each do |referer, path|
      get event_path(event), headers: { "Referer" => referer }.compact

      assert_equal [ path ], css_select("#back-to-wire").pluck("href"), referer
    end
  end

  private
    def assert_hears_of(stream, event)
      get event_path(event)

      name = Turbo::StreamsChannel.signed_stream_name(stream)
      assert_select "turbo-cable-stream-source[signed-stream-name=?]", name
    end

    def pressed(delivery) = css_select("#delivery_#{delivery.id} .list-actions").css("button, a").map { it.text.squish }
    def filled = css_select(".button-primary").map { it.text.squish }
    def deliveries = css_select(".list-item").map { |row| [ *row.css(".list-title, .badge").map(&:text), row.css("> .list-body").map { it.text.squish } ] }
    def tries = css_select(".list-item summary").map { it.text.squish.sub(/\A\S+ /, "") }
    def facts = css_select(".page-header .facts > span").map(&:text)
    def payload = css_select("[id^=payload] code").first.text

    def create_event(body = "{}", source: @source, headers: {}, **)
      source.events.create!(body:, headers:, **)
    end

    # A flow with a case of this name that takes every event and sends none.
    def skipping(label)
      { steps: [ { id: "r1", type: "route", otherwise: [], cases: [
        { id: "c1", label:, match: "all", rules: [ { value: { path: "body.a", fns: [] }, op: "is empty" } ], steps: [] }
      ] } ] }
    end
end
