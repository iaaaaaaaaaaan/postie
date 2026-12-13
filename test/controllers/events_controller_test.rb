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

  test "show has the deliveries of the event, with what went wrong" do
    event = create_event
    { "deploys" => { status: :delivered }, "alerts" => { status: :failed, last_error: "Slack answered 404 no_service" } }.each do |name, attributes|
      destination = Destination::Slack.create!(name:, webhook_url: "http://127.0.0.1:9/a")
      event.deliveries.create!(connection: Connection.create!(source: @source, destination:, transform: sending("Hello")), **attributes)
    end

    get event_path(event)

    assert_equal [ "deploys Delivered", "alerts Slack answered 404 no_service Failed" ], css_select(".list-item").map { |item| item.text.squish }
    assert_select ".panel", text: /No connection sent this event/, count: 0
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
      get event_path(create_event(body))

      assert_response :success
      assert_equal body, css_select(".code-block code").text
    end
  end

  private
    def create_event(body = "{}", source: @source, headers: {}, **)
      source.events.create!(body:, headers:, **)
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
