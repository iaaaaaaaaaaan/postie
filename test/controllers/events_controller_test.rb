require "test_helper"

class EventsControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:one)
    Event.delete_all
    @source = sources(:github)
  end

  test "index lists the newest events first" do
    older = create_event('{"number":1}', created_at: "2026-12-11 12:00:01 UTC")
    newer = create_event('{"number":2}', source: sources(:shop), created_at: "2026-12-11 12:00:02 UTC")

    get events_path

    assert_equal [
      [ "2026-12-11 12:00:02", event_path(newer), "shop", '{"number":2}' ],
      [ "2026-12-11 12:00:01", event_path(older), "github", '{"number":1}' ]
    ], listed_events
    assert_select ".pagination", false
  end

  test "index shows the start of a long payload" do
    create_event "\"#{"é" * 199}END\""

    get events_path

    assert_equal "\"#{"é" * 199}", listed_events.sole.last
  end

  test "index has pages of 50 events" do
    51.times { |number| create_event number.to_s }

    get events_path
    assert_equal 49.downto(0).map { |number| (number + 1).to_s }, listed_events.map(&:last)
    assert_select ".pagination-summary", "1 to 50 of 51 events"
    assert_equal [ nil, events_path(page: 2) ], page_links

    get events_path(page: 2)
    assert_equal [ "0" ], listed_events.map(&:last)
    assert_select ".pagination-summary", "51 to 51 of 51 events"
    assert_equal [ events_path(page: 1), nil ], page_links
  end

  test "index shows the nearest page when a page does not exist" do
    51.times { |number| create_event number.to_s }

    { "0" => "1 to 50", "-1" => "1 to 50", "first" => "1 to 50", [ "2" ] => "1 to 50", "3" => "51 to 51", "9" * 30 => "51 to 51" }.each do |page, summary|
      get events_path(page:)
      assert_select ".pagination-summary", "#{summary} of 51 events"
    end
  end

  test "index filters by source, on every page" do
    51.times { create_event }
    create_event source: sources(:shop)

    get events_path(source_id: @source)

    assert_equal [ "github" ], listed_events.map(&:third).uniq
    assert_select ".pagination-summary", "1 to 50 of 51 events"
    assert_equal [ nil, events_path(source_id: @source, page: 2) ], page_links
    assert_equal [ [ "All sources", events_path, nil ], [ "github", events_path(source_id: @source), "true" ], [ "shop", events_path(source_id: sources(:shop)), nil ] ],
      css_select(".menu a").map { |link| [ link.text.strip, link["href"], link["aria-current"] ] }
  end

  test "index filters only by a source that exists" do
    get events_path(source_id: 0)
    assert_response :not_found

    get events_path(source_id: [ @source.id ])
    assert_response :bad_request
  end

  test "index without events leads to the sources" do
    get events_path

    assert_select ".empty-state", /No events yet/
    assert_select ".empty-state a[href=?]", sources_path
  end

  test "index without sources leads to a new source" do
    Source.delete_all

    get events_path

    assert_select ".empty-state a[href=?]", new_source_path
    assert_select ".menu", false
  end

  test "show" do
    event = create_event '{"a":"<b>","a":[1]}', headers: { "x-github-event" => "push", "accept" => "*/*" }, created_at: "2026-12-11 12:00:01 UTC"

    get event_path(event)

    assert_equal [
      [ "Received (UTC)", "2026-12-11 12:00:01" ], [ "Source", "github" ], [ "Size", "19 Bytes" ],
      [ "accept", "*/*" ], [ "x-github-event", "push" ]
    ], css_select(".attributes-item").map { |item| item.css("dt, dd").map(&:text) }
    assert_select ".attributes a[href=?]", source_path(@source)
    assert_equal <<~JSON.chomp, css_select(".code-block code").text
      {
        "a": [
          1
        ]
      }
    JSON
  end

  test "show says how and when the webhook arrived" do
    at, answered_at = [ 120_000, 135_000 ].map { Time.utc(2026, 12, 11, 12, 0, 1, it) }
    {
      { query_string: "", stored_at: at, answered_at: } => "POST, no query. Stored at 12:00:01.120, then answered 202 at 12:00:01.135.",
      { query_string: "", stored_at: at, answered_at:, answer_status: 200 } => "POST, no query. Stored at 12:00:01.120, then answered 200 at 12:00:01.135.",
      { query_string: "a=<b>" } => "POST ?a=<b>. Stored at 12:00:01.120. postie has no record of its answer.",
      { query_string: "", refused_at: at - 3600, signature_check: "generic" } => "POST, no query. Refused at 11:00:01.120, then let in and stored at 12:00:01.120. The signature matched (Shared secret).",
      { query_string: "", signature_check: "generic", old_secret_id: 1, old_url_id: 2 } => "POST, no query. Stored at 12:00:01.120. postie has no record of its answer. The signature matched (Shared secret), made with a secret that was replaced. It came by a URL that was replaced, while that one still worked."
    }.each do |attributes, text|
      get event_path(create_event(created_at: at, request_method: "POST", **attributes))

      assert_includes css_select("main p").map { |line| line.text.squish }, text
    end
  end

  test "show has the size of what came" do
    get event_path(create_event(read_as: "form", body: '{"a":["1","2"]}', raw_body: "a=1&a=2"))

    assert_select ".attributes-item", /Size\s+7 Bytes/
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

    assert_select ".attributes time", "2026-12-11 09:00:01"
  end

  test "show does not say how an event arrived before postie kept it" do
    get event_path(create_event)

    assert_select "main p", text: /Stored at/, count: 0
  end

  test "show has the deliveries of the event, with what went wrong" do
    event = create_event
    create_delivery event, :delivered, name: "deploys"
    create_delivery event, :failed, name: "alerts", last_error: "Slack answered 404 no_service"

    get event_path(event)

    assert_equal [ "deploys Delivered", "alerts Slack answered 404 no_service Failed" ], css_select(".list-item").map { |item| item.text.squish }
    assert_select ".panel", text: /No connection sent this event/, count: 0
    assert_select ".panel-footer", false
  end

  test "show has the tries of a delivery, oldest first, with what went out and what came back" do
    event = create_event
    create_delivery event, :delivered, [
      { sent_at: "2026-12-11 12:00:01 UTC", duration: 10_020, request_line: "POST ••••••••", request_headers: { "content-type" => "application/json" }, request_body: '{"text":"\u003cb\u003e"}', error: "Slack did not answer <in time>." },
      { sent_at: "2026-12-11 12:01:01 UTC", duration: 999, request_body: "{\"text\":\"a\n[postie kept only the first 16 KB.]", response_code: 503, response_body: "<b>busy</b>\n later" },
      { sent_at: "2026-12-11 12:02:01 UTC", duration: 1000, response_code: 200, response_body: "" }
    ]

    get event_path(event)

    assert_equal [
      "2026-12-11 12:00:01 Slack did not answer <in time>. 10.0 s",
      "2026-12-11 12:01:01 Slack answered 503 999 ms",
      "2026-12-11 12:02:01 Slack answered 200 1.0 s"
    ], css_select("summary").map { |summary| summary.text.squish }
    assert_equal [ "2026-12-11T12:00:01Z", "2026-12-11T12:01:01Z", "2026-12-11T12:02:01Z" ], css_select("summary time").pluck("datetime")
    assert_equal [
      [ [ "Request", "{\n  \"text\": \"<b>\"\n}" ], [ "Request headers", "POST ••••••••\ncontent-type: application/json" ], "There was no answer." ],
      [ [ "Request", "{\"text\":\"a\n[postie kept only the first 16 KB.]" ], [ "Response 503", "<b>busy</b>\n later" ] ],
      [ [ "Request", "{\n  \"text\": \"Hello\"\n}" ], "The answer has no body." ]
    ], css_select(".disclosure .stack").map { |try| try.element_children.map { |part| part.name == "p" ? part.text : [ part.at_css("figcaption").children.first.text.strip, part.at_css("code").text ] } }
    assert_select ".panel-footer", "Times are UTC. postie keeps the last 12 tries of each delivery."
  end

  test "show folds 3 or more tries in a row with the same answer, all but the last" do
    busy = { response_code: 503, response_body: "busy" }
    event = create_event

    {
      [ busy ] * 8 => [ [ "7 earlier tries, the same answer", 7 ], "503" ],
      [ busy ] * 2 => [ "503", "503" ],
      [ *[ busy ] * 3, { **busy, response_body: "down" }, *[ busy ] * 2, { **busy, response_code: 500 } ] => [ [ "2 earlier tries, the same answer", 2 ], "503", "503", "503", "503", "500" ],
      [ *[ { error: "Slack did not answer in time." } ] * 3, { error: "The request to Slack failed." } ] => [ [ "2 earlier tries, the same error", 2 ], "time.", "failed." ]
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
      event = create_event
      count.times { create_delivery event, :failed, [ { response_code: 503, response_body: "busy" } ] * 4 }
      get event_path(event)

      queries = 0
      ActiveSupport::Notifications.subscribed(->(*) { queries += 1 }, "sql.active_record") { get event_path(event) }
      queries
    end

    assert_operator one, :>, 0
    assert_equal one, three
  end

  test "show in its Turbo Frame has the frame without the nav" do
    event = create_event
    frame = ActionView::RecordIdentifier.dom_id(event)

    get event_path(event), headers: { "Turbo-Frame" => frame }

    assert_select "turbo-frame##{frame}"
    assert_select "nav", false
  end

  test "show without deliveries says so" do
    get event_path(create_event)

    assert_select ".panel", /Deliveries\s+No connection sent this event\./
  end

  test "show has the numbers of a payload as received" do
    get event_path(create_event('{"a":10.00,"b":1e400,"c":12345678901234567890.123}'))

    assert_equal <<~JSON.chomp, css_select(".code-block code").text
      {
        "a": 10.00,
        "b": 1e400,
        "c": 12345678901234567890.123
      }
    JSON
  end

  [ "[" * 101 + "]" * 101, '"\u0000<script>"' ].each do |body|
    test "show has #{body.truncate(20)} as received" do
      get event_path(create_event.tap { it.update_columns(body:) }) # postie took JSON of 101 levels once

      assert_response :success
      assert_equal body, css_select(".code-block code").text
    end
  end

  private
    def create_event(body = "{}", source: @source, headers: {}, **)
      source.events.create!(body:, headers:, **)
    end

    def create_delivery(event, status, attempts = [], name: "deploys", **)
      destination = Destination::Slack.create!(name:, webhook_url: "http://127.0.0.1:9/a")
      delivery = event.deliveries.create!(connection: Connection.create!(source: @source, destination:, transform: sending("Hello")), status:, **)
      attempts.each { |attempt| delivery.attempts.create!(sent_at: Time.current, duration: 212, request_body: '{"text":"Hello"}', **attempt) }
    end

    def listed_events
      css_select(".log-row").map do |row|
        received, source, payload = row.css("td").drop(1)
        [ received.text, received.at_css("a")["href"], source.text, payload.text ]
      end
    end

    def page_links
      css_select(".pagination .button").map { |button| button["href"] }
    end
end
