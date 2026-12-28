require "test_helper"
require "test_helpers/delivery_test_helper"
require "test_helpers/worker_test_helper"

class CausesControllerTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper
  include DeliveryTestHelper, WorkerTestHelper

  REFUSED = Destination::Slack.new.explain(404, "no_service")

  setup do
    sign_in_as users(:one)
    @github = sources(:github)
    @deploys = connect(@github, "#deploys")
    receive_event(@github, { @deploys => :delivered }) # past its first message
  end

  test "the guide of a first run speaks for its message that failed, and a row for the same cause comes with a second failure" do
    Delivery.delivered.delete_all
    lone = receive_event(@github, { @deploys => :failed })
    get wire_path
    assert_empty rows
    assert_equal [ [ wire_path(anchor: "needs"), "1 failed Show it" ] ], css_select(".shell-alarm").map { [ it["href"], it.text.squish ] }
    assert_select "#needs + .beacon h1", "#deploys did not take the message"

    lone.deliveries.destroy_all
    Cause.delete_all
    receive_event(@github, { connect(@github, "#eng") => :failed })
    receive_event(@github, { @deploys => :failed })
    get wire_path

    assert_select ".beacon h1", "#deploys did not take the message"
    assert_equal [ "#eng does not take what postie sends" ], rows.map { it.at_css("h3").text }

    receive_event(@github, { @deploys => :failed })
    get wire_path
    assert_select ".beacon h1", "#deploys did not take the message"
    assert_equal [ "#eng does not take what postie sends", "#deploys does not take what postie sends" ], rows.map { it.at_css("h3").text }
    assert_select ".list-item form button", "Send all 2 again"
    assert_equal [ [], [] ], filled, "the guide has the button for what to do now"
  end

  test "the wire has one row for each cause, which says what happened and what to do" do
    travel_to Time.utc(2026, 12, 19, 9, 12)
    3.times { receive_event(@github, { @deploys => :failed }) }
    travel 4.minutes
    receive_event(@github, { connect(@github, "#eng") => :failed }).deliveries.sole.attempts.sole.update!(response_body: "")
    get wire_path

    assert_equal [ "#deploys does not take what postie sends", "#eng does not take what postie sends" ], rows.map { it.at_css("h3").text }
    assert_equal [ "3 failed", "1 failed" ], rows.map { it.at_css(".badge").text }
    assert_equal [
      REFUSED,
      "They came from github since 09:12 UTC, the newest 4 min ago."
    ], words(rows.first)
    assert_equal [ "Slack answered 404 Not Found. Nothing is at this URL. The route moved or is gone. Repair it there or in postie.", "It came from github now." ], words(rows.last)
    assert_equal [ "Edit #deploys", "Send all 3 again", "See the events", "Mark as not needed" ], pressed(rows.first)
    assert_equal [ edit_destination_path(@deploys.destination), wire_path(cause_id: Cause.order(:id).first, anchor: "events") ], rows.first.css(".list-actions a").map { it["href"] }

    Attempt.where(delivery: @deploys.deliveries).update_all(response_code: 302, response_body: "")
    get wire_path
    assert_equal @deploys.destination.explain(302, ""), words(rows.first).first
  end

  test "the first row that failed has the filled button: the repair, and after that or where another try can help, to send again" do
    setup, outage = receive_event(@github, { @deploys => :failed }), receive_event(@github, { connect(@github, "#eng") => :retrying })
    outage.deliveries.sole.update!(status: :failed, last_error: Delivery::GAVE_UP).then { fail_as_postie_does(outage.deliveries.sole) }
    get wire_path
    assert_equal [ [ "Edit #deploys" ], [] ], filled

    travel 1.second
    @deploys.destination.update!(webhook_url: "http://127.0.0.1:9/b")
    get wire_path
    assert_equal [ [ "Send it again" ], [] ], filled
    assert_equal "#{REFUSED} #deploys changed since then.", words(rows.first).first

    @deploys.pause
    get wire_path
    assert_equal [ [], [ "Send it again" ], [] ], filled, "nothing goes out through what is paused, which has a row of its own"
    assert_equal [ "Resume" ], pressed(rows[2])

    setup.deliveries.sole.update!(status: :delivered)
    get wire_path
    assert_equal [ [ "Send it again" ] ], filled.reject(&:empty?)
  end

  test "a row says what each kind of cause is about, and leads to the place of the repair" do
    endpoint = connect_endpoint("Billing API")
    receive_event(@github, { endpoint => :failed }).deliveries.sole.tap { |delivery| put_under(delivery, 401) }
    broken = receive_event(@github, { @deploys => :queued }).deliveries.sole.tap { it.update!(status: :failed, last_error: "The transform stopped: no text.") }
    fail_as_postie_does(broken)
    receive_event(@github, { @deploys => :delivered })
    get wire_path

    assert_equal [ "Billing API refuses postie's credential", "github to #deploys cannot send some events" ], rows.map { it.at_css("h3").text }
    assert_operator words(rows.first).first, :end_with?, "It refused postie's credentials. Give Billing API one that works."
    assert_equal "The transform stopped: no text. Change the connection so that it makes a message of it.", words(rows.last).first
    assert_equal [ edit_connection_path(@deploys, event_id: broken.event), event_path(broken.event) ], rows.last.css(".list-actions a").map { it["href"] }
  end

  test "an event too large to transform has a row of its own, which offers only what can help" do
    receive_event(@github, { @deploys => :queued }).deliveries.sole.update!(status: :failed, last_error: "The transform stopped: no text.")
    fail_as_postie_does(Delivery.failed.sole)
    large = stub_const(Transform, :LARGEST_EVENT, 1.kilobyte) { perform_enqueued_jobs { @github.events.create!(headers: {}, body: %({"note":"#{"x" * (2.kilobytes - 11)}"})) } }
    get wire_path

    assert_equal [ "github to #deploys cannot send some events", "github to #deploys cannot send events this large" ], rows.map { it.at_css("h3").text }
    assert_equal [ "The event is too large to transform. It has 2 KB, and a transform takes up to 1 KB. The page of the event downloads all of it.",
      "Another try gets the same result, so postie makes none. 1 delivery came from github now." ], words(rows.last)
    assert_equal [ event_path(large) ], rows.last.css(".list-actions a").map { it["href"] }
    assert_equal [ "See the event", "Mark as not needed" ], pressed(rows.last)
    assert_select rows.first, ".list-actions a[href^=?]", edit_connection_path(@deploys)

    post cause_check_path(Cause.large.sole)
    assert_equal "Another try gets the same result, so postie makes none.", flash[:alert]
  end

  test "a transform that the server stopped when it ran out of memory has a row that asks for memory, and another try" do
    running_out_of_memory { perform_enqueued_jobs { @github.events.create!(headers: {}, body: "{}") } }
    get wire_path

    assert_equal "The transform stopped because the server ran out of memory. Give postie's server more memory, then send it again.", words(rows.sole).first
    assert_equal [ [ "Send it again" ] ], filled, "no change of the connection helps"
  end

  test "what the server had no memory for and what makes no message have a row each, with its own way out" do
    @deploys.update!(transform: sending({ path: "body.missing" }))
    perform_enqueued_jobs { @github.events.create!(headers: {}, body: "{}") }
    running_out_of_memory { perform_enqueued_jobs { @github.events.create!(headers: {}, body: "{}") } }
    travel 1.second
    @deploys.update!(transform: sending("Hello"))
    get wire_path

    assert_equal [ "github to #deploys cannot send some events", "github to #deploys ran out of memory" ],
      rows.map { |row| row.at_css("h3").text }
    assert_equal [ [ "Edit the connection", "Send it again" ], [ "Send it again" ] ],
      rows.map { |row| pressed(row) - [ "See the event", "Mark as not needed" ] }
    assert_match(/ The connection changed since then\.\z/, words(rows.first).first)
    assert_match(/ Give postie's server more memory, then send it again\.\z/, words(rows.last).first)
  end

  { "a refusal" => 404, "postie gave up" => nil }.each do |failed, code|
    test "a row says that a message may have arrived when no answer came to an earlier try, whatever came later: #{failed}" do
      delivery = receive_event(@github, { @deploys => :retrying }).deliveries.sole
      delivery.attempts.sole.update!(no_answer)
      answer = code ? { response_code: code } : { error: "The request to Slack failed." }
      delivery.attempts.create!(sent_at: Time.current, duration: 81, request_body: "{}", **answer)
      delivery.update!(status: :failed, last_error: (Delivery::GAVE_UP unless code))
      fail_as_postie_does(delivery)
      get wire_path
      assert_includes words(rows.sole).first, " The message may have arrived in a try that got no answer. If it is sent again, Slack may show it twice."

      receive_event(@github, { @deploys => :retrying }).deliveries.sole.update!(status: :failed, cause:)
      get wire_path
      assert_includes words(rows.sole).first, " Some messages may have arrived in tries that got no answer. If they are sent again, Slack may show them twice."
    end
  end

  test "a transform that makes no message after an answer is what a row and a line tell of, and not the answer" do
    @deploys.update!(transform: sending({ path: "body.missing" }))
    delivery = receive_event(@github, { @deploys => :retrying }).deliveries.sole
    delivery.update_columns(next_attempt_at: Time.current)
    perform_enqueued_jobs { DeliveryJob.perform_later(delivery.target.id) }
    get wire_path

    error = "Slack needs text, and the text is empty"
    assert_equal "#{error}. Change the connection so that it makes a message of it.", words(rows.sole).first
    assert_equal error, css_select(".line-end-why").first.text
  end

  test "a destination that is down has a row while its deliveries wait" do
    receive_event(@github, { @deploys => :retrying })
    @deploys.destination.update_columns(health: "down", failing_since: Time.utc(2026, 12, 19, 5), last_answer: "503 Service Unavailable", next_turn_at: 5.minutes.from_now)
    Cause.behind(:outage, @deploys.destination)
    travel_to(Time.utc(2026, 12, 19, 9)) { get wire_path }

    assert_equal [ "#deploys is down", "Retrying · 1 held" ], [ rows.sole.at_css("h3").text, rows.sole.at_css(".badge").text ]
    assert_equal [ "Its last answer was 503 Service Unavailable. Once one message gets through, the others follow by themselves.",
      "Down since 05:00 UTC. postie tries the oldest every 5 minutes, and gives up on one 3 days after it came." ], words(rows.sole)
    assert_equal [ [ "Edit #deploys", "Try it now" ], [] ], [ pressed(rows.sole), *filled ]

    stub_const(Event, :KEPT_FOR, 1.day) { get wire_path }
    assert_match(/ and gives up on one 1 day after it came\.\z/, words(rows.sole).last)
  end

  test "a check says that others follow only when the check would send them, failed or waiting" do
    deliveries = 3.times.map { receive_event(@github, { @deploys => :retrying }).deliveries.sole }
    @deploys.destination.update_columns(health: "down", failing_since: 1.hour.ago, last_answer: "503 Service Unavailable", next_turn_at: 5.minutes.from_now)
    outage = Cause.behind(:outage, @deploys.destination)
    deliveries.first.update_columns(status: "failed", cause_id: outage.id, last_error: "404 Not Found")

    post cause_check_path(outage)
    follow_redirect!
    assert_select ".list-item [role=status]", "postie is sending one message to #deploys. The others follow once it arrived."
  end

  test "a check at a destination that is down, with one message waiting, says of no others" do
    receive_event(@github, { @deploys => :retrying })
    @deploys.destination.update_columns(health: "down", failing_since: 1.hour.ago, last_answer: "503 Service Unavailable", next_turn_at: 5.minutes.from_now)
    outage = Cause.behind(:outage, @deploys.destination)

    post cause_check_path(outage)
    follow_redirect!
    assert_select ".list-item [role=status]", "postie is sending one message to #deploys."
  end

  test "a destination that is down has no row once nothing waits for it, and its paused connection has one" do
    receive_event(@github, { @deploys => :retrying })
    @deploys.destination.update_columns(health: "down", failing_since: 1.hour.ago, last_answer: "503 Service Unavailable", next_turn_at: 5.minutes.from_now)
    Cause.behind(:outage, @deploys.destination)
    @deploys.pause
    get wire_path

    assert_equal [ [ "github to #deploys", "Paused · 1 held" ] ], rows.map { [ it.at_css("h3").text, it.at_css(".badge").text ] }
    assert_equal [ [ "Resume" ] ], rows.map { pressed(it) }
    assert_select ".shell-alarm", false
  end

  test "a destination that is down is in the navigation and has a row also while nothing waits for it" do
    @deploys.destination.update_columns(health: "down", failing_since: Time.utc(2026, 12, 19, 5), last_answer: "503 Service Unavailable")
    travel_to(Time.utc(2026, 12, 19, 9)) { get wire_path }

    assert_equal [ [ "github to #deploys", "Retrying" ] ], rows.map { [ it.at_css("h3").text, it.at_css(".badge").text ] }
    assert_equal [ "#deploys down since 05:00 UTC. The next event tries it. Last answer 503 Service Unavailable." ], words(rows.sole)
    assert_equal [ "1 down Show it" ], css_select(".shell-alarm").map { it.text.squish }
  end

  test "what comes after five rows is a list, and its row and its events are a click away" do
    causes = 7.times.map { |number| receive_event(@github, { connect(@github, "#team#{number}") => :failed }).deliveries.sole.reload.cause }
    get wire_path

    assert_equal causes.first(5).map { "cause_#{it.id}" }, rows.pluck("id")
    assert_select "summary", "2 more need you"
    connect(@github, "#resumed").tap(&:pause).resume
    get wire_path
    assert_select "summary", { text: "2 more need you" }, "what only answers needs nobody"
    assert_equal [ [ wire_path(cause_id: causes.last, anchor: "cause_#{causes.last.id}"), "#team6 does not take what postie sends 1 failed" ] ],
      css_select(".wire-more li").to_a.last(1).map { [ it.at_css("a")["href"], it.text.squish ] }

    get wire_path(cause_id: causes.last)
    assert_equal [ *causes.first(4), causes.last ].map { "cause_#{it.id}" }, rows.pluck("id")
    assert_equal [ event_path(causes.last.deliveries.sole.event_id) ], css_select(".line-link").pluck("href")
  end

  test "an outage in the list leads to its row, though no event failed for it" do
    5.times { |number| receive_event(@github, { connect(@github, "#team#{number}") => :failed }) }
    warehouse = connect(@github, "Warehouse")
    receive_event(@github, { warehouse => :retrying })
    warehouse.destination.update_columns(health: "down", failing_since: 1.hour.ago, next_turn_at: 5.minutes.from_now)
    outage = Cause.behind(:outage, warehouse.destination)
    get wire_path
    assert_select ".wire-more a[href=?]", wire_path(cause_id: outage, anchor: "cause_#{outage.id}"), "Warehouse is down"

    get wire_path(cause_id: outage)
    assert_response :success
    assert_includes rows.map { it.at_css("h3").text }, "Warehouse is down"
    assert_select ".empty-state", /No event failed at Warehouse\./
  end

  test "the words of a row over one failure speak of one" do
    receive_event(@github, { @deploys => :failed })
    get wire_path
    assert_select "dialog p", "It counts as failed no longer, and #deploys never gets it. postie keeps the event until it is 30 days old, and you can still send it again from its page."

    post cause_check_path(cause)
    follow_redirect!
    assert_select ".list-item [role=status]", "postie is sending one message to #deploys."
  end

  test "a press sends one message first, and a second press says that it runs already" do
    2.times { receive_event(@github, { @deploys => :failed }) }
    get wire_path

    assert_enqueued_with(job: DeliveryJob) { post cause_check_path(cause), headers: { "Referer" => wire_url(find: "x") } } # the next turn of the line of #deploys sends it
    assert_redirected_to wire_path(find: "x")
    assert_nil flash[:alert]
    follow_redirect!
    assert_select ".list-item [role=status]", "postie is sending one message to #deploys. The others follow once it arrived."
    assert_select ".list-item button[disabled] span:not([aria-hidden])", "Sending one…"
    assert_equal [ [] ], filled, "while it runs there is nothing to press"
    assert_not_includes pressed(rows.sole), "Mark as not needed", "the check decides about them"

    assert_no_enqueued_jobs { post cause_check_path(cause) }
    assert_equal "A check runs already.", flash[:alert]
  end

  test "a row says that nobody was told, and leads to the choice, while nobody can hear of it" do
    receive_event(@github, { @deploys => :failed })
    get wire_path
    assert_no_match(/Nobody was told/, rows.sole.text)

    without_mail { get wire_path }
    assert_equal "Nobody was told of this. Choose where alerts go", words(rows.sole).last
    assert_select ".list-item .note a[href=?]", destinations_path(anchor: "alerts")

    cause.update!(alerted_at: Time.current)
    without_mail { get wire_path }
    assert_no_match(/Nobody was told/, rows.sole.text)
  end

  test "a check says that its message waits while postie sends nothing" do
    create_queue_tables
    2.times { receive_event(@github, { @deploys => :failed }) }
    post cause_check_path(cause)
    travel 2.minutes
    get wire_path

    assert_select ".list-item [role=status]",
      "One message to #deploys waits until postie sends again. The others follow once it arrived."
    assert_select ".list-item button[disabled] span:not([aria-hidden])", "Waiting…"
  end

  test "a check that failed says why, with its time and that nothing else went out" do
    2.times { receive_event(@github, { @deploys => :failed }) }
    travel_to Time.utc(2026, 12, 19, 14, 3)
    cause.checks.create!(user: users(:one), delivery: Delivery.first, error: "Slack answered 403 Forbidden.", ended_at: Time.current)
    get wire_path

    assert_select ".list-item .note", "The check failed at 14:03 UTC. Slack answered 403 Forbidden. Nothing else went out."
    assert_select ".list-item form button", "Send all 2 again"

    cause.checks.last.update!(error: "The transform stopped: no total for this order")
    get wire_path
    assert_select ".list-item [role=status]", "The check failed at 14:03 UTC. The transform stopped: no total for this order. Nothing else went out."

    cause.checks.last.update!(error: REFUSED)
    get wire_path
    assert_select ".list-item [role=status]", "The check failed in the same way at 14:03 UTC. Nothing else went out."

    cause.checks.last.update!(delivery: nil, refused_ids: Delivery.failed.ids)
    get wire_path
    assert_select ".list-item [role=status]",
      "The check failed in the same way at 14:03 UTC. postie tried 2 messages, and nothing else went out."
  end

  { "the destination refused" => nil, "the connection made no message of" => "The transform stopped: no text." }.each do |failed, error|
    test "what #{failed} says how it goes once it is on its way again" do
      first, second = 2.times.map do
        receive_event(@github, { @deploys => error ? :queued : :failed }).deliveries.sole.tap { |delivery| delivery.update!(status: :failed, last_error: error).then { fail_as_postie_does(delivery) } }
      end
      assert_equal error ? @deploys : @deploys.destination, Cause.sole.place

      Delivery.failed.send_again(by: users(:one))
      get wire_path
      assert_equal [ "Sending 2 to #deploys again 2 waiting These go out oldest first, up to 1 a second." ], rows.map { it.text.squish }

      first.update!(status: :delivered)
      get wire_path
      assert_equal [ "Sending 1 to #deploys again 1 waiting" ], rows.map { it.text.squish }

      Cause.sole.checks.create!(user: users(:one), ended_at: Time.current)
      get wire_path
      assert_equal [ "Sending 1 to #deploys again 1 waiting One message arrived." ], rows.map { |row| row.text.squish }
      assert second.reload.pending?
    end
  end

  test "a row of what failed says how many of its messages are waiting again" do
    3.times { receive_event(@github, { @deploys => :failed }) }
    Delivery.where(id: Delivery.failed.first).send_again(by: users(:one))
    get wire_path

    assert_match(/ 1 more is waiting again\.\z/, words(rows.sole).last)
  end

  test "what waits for a paused connection is in its row, and in no row that says it goes out" do
    2.times { receive_event(@github, { @deploys => :failed }) }
    Delivery.failed.send_again(by: users(:one))
    @deploys.pause
    get wire_path

    assert_equal [ [ "wire_connection_#{@deploys.id}", "Paused · 2 held" ] ], rows.map { [ it["id"], it.at_css(".badge").text ] }
  end

  test "a check whose answer got lost says once that the message may be there, and what a repeat does at its kind" do
    endpoint = connect_endpoint("Billing API")
    [ [ @deploys, "Slack" ], [ endpoint, "The endpoint" ] ].each do |connection, who|
      2.times do
        receive_event(@github, { connection => :retrying }).deliveries.sole.tap do |delivery|
          delivery.attempts.sole.update!(no_answer(who))
          delivery.update!(status: :failed, last_error: Delivery::GAVE_UP)
          fail_as_postie_does(delivery)
        end
      end
      delivery = Delivery.failed.where(connection:).first
      check = cause.checks.create!(user: users(:one), delivery:)
      delivery.attempts.create!(sent_at: Time.current, duration: 10_000, request_body: "{}", **no_answer(who))
      check.stop("#{who} did not answer in time.")
    end
    get wire_path

    slack, http = rows.map { it.text.squish }
    assert_equal 1, slack.scan("may have arrived").size, slack
    assert_match(/Slack did not answer in time\. The check failed in the same way at \d\d:\d\d UTC\. The message may have/, slack)
    assert_includes slack, "The message may have arrived in a try that got no answer. If it is sent again, Slack may show it twice. Nothing else went out."
    assert_equal 1, http.scan("may have arrived").size, http
    assert_includes http, " UTC. The message may have arrived in a try that got no answer. If it is sent again, it has the same ID, which marks it as a repeat. Nothing else went out."

    travel 1.second
    cause.checks.create!(user: users(:one), delivery: Delivery.failed.where(connection: endpoint).first)
    travel Cause::Check::LOST_AFTER + 1.second
    Cause::Check.recover
    get wire_path
    assert_equal 1, rows.last.text.scan("may have arrived").size, "a check that postie stopped says it itself"
  end

  test "a check that the destination answered leaves the row to say that the newest failure may have arrived" do
    endpoint = connect_endpoint("Billing API")
    deliveries = 2.times.map do
      receive_event(@github, { endpoint => :retrying }).deliveries.sole.tap do |delivery|
        delivery.attempts.sole.update!(no_answer("The endpoint"))
        delivery.update!(status: :failed, last_error: Delivery::GAVE_UP)
        fail_as_postie_does(delivery)
      end
    end
    check = cause.checks.create!(user: users(:one), delivery: deliveries.first)
    deliveries.first.attempts.create!(sent_at: Time.current, duration: 81, request_body: "{}", response_code: 500, response_body: "")
    check.stop("The endpoint answered 500 Internal Server Error.")
    get wire_path

    row = rows.sole.text.squish
    assert_match(/The check failed at \d\d:\d\d UTC\. The endpoint answered 500 Internal Server Error\. Nothing else went out\./, row)
    assert_equal 1, row.scan("may have arrived").size, row
    assert_includes row, " If they are sent again, they have the same IDs, which mark them as repeats."
  end

  test "a lone failure whose answer got lost may have arrived also after a check that got an answer" do
    delivery = receive_event(@github, { @deploys => :retrying }).deliveries.sole
    delivery.attempts.sole.update!(no_answer)
    delivery.update!(status: :failed, last_error: Delivery::GAVE_UP)
    fail_as_postie_does(delivery)
    check = cause.checks.create!(user: users(:one), delivery:)
    delivery.attempts.create!(sent_at: Time.current, duration: 81, request_body: "{}", response_code: 500, response_body: "")
    check.stop("Slack answered 500 Internal Server Error.")

    get wire_path
    row = rows.sole.text.squish
    assert_match(/The check failed at \d\d:\d\d UTC\. Slack answered 500 Internal Server Error\./, row)
    assert_equal 1, row.scan("may have arrived").size, row

    get event_path(delivery.event)
    assert_select "#delivery_#{delivery.id} p", /may have arrived in a try that got no answer\. If it is sent again, Slack may show it twice\./
  end

  test "a check that may have sent its message says so also when a pause or a wait takes the place of its verdict" do
    endpoint = connect_endpoint("Billing API")
    deliveries = [ @deploys, endpoint ].map do |connection|
      receive_event(@github, { connection => :retrying }).deliveries.sole.tap do |delivery|
        delivery.attempts.sole.update!(response_code: 404) unless connection == @deploys
        delivery.update!(status: :failed, last_error: (Delivery::GAVE_UP if connection == @deploys))
        fail_as_postie_does(delivery)
      end
    end
    deliveries.each { |delivery| delivery.cause.checks.create!(user: users(:one), delivery:).stop(Cause::Check::STOPPED) }
    @deploys.pause
    endpoint.destination.update_columns(health: "throttled", next_turn_at: 1.minute.from_now)
    get wire_path

    outage, setup = rows.map { it.text.squish }
    assert_match(/#deploys was down too long.*may have arrived.*github to #deploys is paused/, outage)
    assert_match(/Billing API does not take what postie sends.*may have arrived.*Billing API asked postie to wait/, setup)
    assert_equal [ 1, 1 ], [ outage, setup ].map { it.scan("may have arrived").size }
  end

  test "a row names who started a check after which others failed again" do
    users(:one).update!(full_name: "Avery Stone")
    2.times { receive_event(@github, { @deploys => :failed }) }
    cause.checks.create!(user: users(:one), ended_at: Time.current)
    Delivery.failed.update_all(resent_at: Time.current)
    get wire_path

    assert_select ".list-item [role=status]", /\AOne message arrived in the check that Avery Stone \(one@example\.com\) started at \d\d:\d\d UTC, but 2 of the others failed again\.\z/
  end

  test "what failed before its connection moved has a row that names both places, on its own and among the events" do
    delivery = receive_event(@github, { @deploys => :failed }).deliveries.sole
    @deploys.update!(destination: Destination::Http.create!(name: "ledger", url: "http://127.0.0.1:9/a"), transform: Transform.starter("http"))
    get wire_path(cause_id: cause)

    assert_equal "github to ledger has not sent what failed before it came here", rows.sole.at_css("h3").text
    assert_equal "#{REFUSED} It goes to ledger now. What failed at #deploys can go there too.", words(rows.sole).first
    assert_select ".chip", "Failed before ledger"
    without_mail { get wire_path }
    assert_no_match(/Nobody was told/, rows.sole.text, "whoever moved it knows")
    post cause_dismissal_path(cause), params: { failed_until: Time.current.iso8601(6) }
    assert_equal "1 delivery of github to ledger no longer counts as failed.", flash[:notice]

    delivery.reload.update!(status: :delivered, delivered_at: Time.current)
    get wire_path
    assert_equal [ "github to ledger delivers again" ], rows.map { it.at_css("h3").text }

    ledger = receive_event(@github, { @deploys => :failed }).deliveries.sole.destination
    [ Destination::Http.create!(name: "billing", url: "http://127.0.0.1:9/b"), ledger ].each { @deploys.update!(destination: it) }
    get wire_path(cause_id: cause)
    assert_select ".chip", "Failed at ledger"
  end

  test "nothing to press for what is paused or asked to wait" do
    receive_event(@github, { @deploys => :failed })
    @deploys.pause
    get wire_path
    assert_select ".list-item form[action='#{cause_check_path(cause)}']", false
    assert_select ".list-item [role=status]", "github to #deploys is paused, and nothing goes out until someone resumes it."
    assert_select ".list-actions a[href='#{edit_connection_path(@deploys)}']", "See the connection"

    eng = connect(@github, "#eng")
    eng.update!(destination: @deploys.destination)
    receive_event(@github, { eng => :failed })
    eng.pause
    get wire_path
    assert_select ".list-item [role=status]", "Every connection of these is paused, and nothing goes out until someone resumes it."
    assert_select ".list-actions a[href='#{connections_path}']", "See the connections"
    eng.destroy

    @deploys.resume
    @deploys.destination.update_columns(health: "throttled", next_turn_at: Time.utc(2030, 1, 1, 14, 2))
    get wire_path
    assert_select ".list-item form[action='#{cause_check_path(cause)}']", false
    assert_select ".list-item [role=status]", "#deploys asked postie to wait until 01 Jan 14:02 UTC. Send it after that."

    assert_no_enqueued_jobs { post cause_check_path(cause) }
    assert_match(/asked postie to wait/, flash[:alert])
  end

  test "letting go counts only what the page showed, and the row leaves" do
    2.times { receive_event(@github, { @deploys => :failed }) }
    get wire_path
    until_then = css_select(".list-item dialog input[name=failed_until]").sole["value"]
    travel 1.second
    late = receive_event(@github, { @deploys => :failed })

    post cause_dismissal_path(cause), params: { failed_until: until_then }, headers: { "Referer" => wire_url(find: "x") }
    assert_redirected_to wire_path(find: "x")
    assert_equal "2 deliveries of #deploys no longer count as failed.", flash[:notice]
    assert_equal [ late.id ], Delivery.failed.pluck(:event_id)

    get wire_path
    assert_equal [ "1 failed" ], rows.map { it.at_css(".badge").text }
    post cause_dismissal_path(cause), params: { failed_until: Time.current.iso8601(6) }
    get wire_path
    assert_select ".list-item, .shell-alarm", false
  end

  test "letting go needs a time" do
    receive_event(@github, { @deploys => :failed })

    post cause_dismissal_path(cause)
    assert_response :bad_request
    post cause_dismissal_path(cause), params: { failed_until: "yesterday" }
    assert_response :bad_request
    assert_equal 1, Delivery.failed.count
  end

  test "what arrived after a check stays on the wire for ten minutes, and what nobody needs does not" do
    receive_event(@github, { @deploys => :failed })
    arrived = cause
    arrive Delivery.all
    receive_event(@github, { connect(@github, "#eng") => :failed })
    cause.dismiss(by: users(:one), failed_until: Time.current)
    get wire_path

    assert_equal [ "#deploys delivers again" ], rows.map { it.at_css("h3").text }
    assert_equal "cause_#{arrived.id}", rows.sole["id"]
    assert_equal [ "Healthy", [] ], [ rows.sole.at_css(".badge").text, pressed(rows.sole) ]
    assert_equal "1 message that had failed arrived. Settled now.", words(rows.sole).first

    again = receive_event(@github, { @deploys => :retrying })
    get wire_path
    assert_equal [ [ "github to #deploys", "Retrying · 1 held" ] ], rows.map { [ it.at_css("h3").text, it.at_css(".badge").text ] }, "it does not deliver any more"
    @deploys.destination.update_columns(health: "throttled", next_turn_at: 1.minute.from_now)
    get wire_path
    assert_empty rows, "it takes nothing for a while"
    @deploys.destination.update_columns(health: "up", next_turn_at: nil)
    again.deliveries.destroy_all
    get wire_path
    assert_equal [ "#deploys delivers again" ], rows.map { it.at_css("h3").text }

    travel 11.minutes
    get wire_path
    assert_empty rows
  end

  test "an outage is news when its destination answered again, and says how long it was down only when that was its end" do
    destination = @deploys.destination
    destination.update_columns(health: "down", failing_since: 23.minutes.ago)
    outage = Cause.behind(:outage, destination, since: 23.minutes.ago)
    destination.hear(Delivery.last, Destination::Delivered.new(exchange: nil), Time.current)
    get wire_path
    assert_equal [ "#deploys delivers again" ], rows.map { it.at_css("h3").text }
    assert_equal "It was down for 23 min. Settled now.", words(rows.sole).first

    travel 11.minutes
    gave_up = 2.times.map { receive_event(@github, { @deploys => :retrying }).deliveries.sole.tap { it.update_columns(status: "failed", last_error: Delivery::GAVE_UP) } }
    gave_up.each { fail_as_postie_does(it) }
    assert_not_equal outage, cause
    travel 1.hour
    gave_up.first.update!(status: :delivered, delivered_at: Time.current)
    post cause_dismissal_path(cause), params: { failed_until: Time.current.iso8601(6) }
    get wire_path
    assert_equal "1 message that had failed arrived. Settled now.", words(rows.sole).first

    travel 11.minutes
    receive_event(@github, { @deploys => :retrying }).deliveries.sole.tap { it.update_columns(status: "failed", last_error: Delivery::GAVE_UP) }.then { fail_as_postie_does(it) }
    travel 1.hour
    post cause_dismissal_path(cause), params: { failed_until: Time.current.iso8601(6) }
    get wire_path
    assert_empty rows, "nothing arrived, and a person let it go"
  end

  test "an outage that its connection left is no news, since its destination never answered" do
    receive_event(@github, { @deploys => :retrying }).deliveries.sole.tap { it.update_columns(status: "failed", last_error: Delivery::GAVE_UP) }.then { fail_as_postie_does(it) }
    travel 3.hours
    @deploys.update!(destination: Destination::Slack.create!(name: "#eng", webhook_url: "http://127.0.0.1:9/b"))
    get wire_path

    assert_equal [ "github to #eng has not sent what failed before it came here" ], rows.map { it.at_css("h3").text }
    assert_no_match(/#deploys delivers again/, rows.map(&:text).join)
  end

  test "a failure that nobody repaired goes with its event, and that is no news" do
    destination = @deploys.destination
    destination.update_columns(health: "down", failing_since: 3.hours.ago)
    receive_event(@github, { @deploys => :retrying }).deliveries.sole.tap { it.update_columns(status: "failed", last_error: Delivery::GAVE_UP) }.then { fail_as_postie_does(it) }
    destination.hear(Delivery.last, Destination::Delivered.new(exchange: nil), Time.current)
    get wire_path
    assert_equal [ "#deploys was down too long" ], rows.map { it.at_css("h3").text }

    travel 31.days
    sign_in_as users(:one)
    Event.expire
    receive_event(@github, { @deploys => :delivered })
    2.times do
      get wire_path
      assert_select "h1", "The wire"
      assert_empty rows
      Delivery.recover
    end
    assert_empty Cause.unsettled
  end

  test "a failure that expires is no news, though another of its cause arrived weeks ago" do
    first, second = 2.times.map { receive_event(@github, { @deploys => :failed }).deliveries.sole }
    travel 60.days
    second.update!(status: :delivered, delivered_at: Time.current)

    travel 30.days + 1.minute
    second.event.update_columns(created_at: 1.day.ago)
    sign_in_as users(:one)
    Event.expire
    Delivery.recover
    get wire_path

    assert_equal [ second ], first.cause.deliveries
    assert_select "h1", "The wire"
    assert_empty rows
    assert_empty Cause.unsettled
  end

  test "a row that is repaired or resumed answers at its place, before what failed after it" do
    first, = [ @deploys, connect(@github, "#eng"), connect(@github, "#ops") ].each { receive_event(@github, { it => :failed }) }
    arrive Delivery.where(connection: first)
    paused = [ connect(@github, "#a"), connect(@github, "#b") ].each(&:pause)
    paused.first.resume
    get wire_path

    assert_equal [ [ "#deploys delivers again", "Healthy" ], [ "#eng does not take what postie sends", "1 failed" ], [ "#ops does not take what postie sends", "1 failed" ],
      [ "github to #a", "Quiet" ], [ "github to #b", "Paused" ] ], rows.map { [ it.at_css("h3").text, it.at_css(".badge").text ] }
    assert_equal [ "Resumed now. Events go out as they come." ], words(rows[3])

    travel 11.minutes
    get wire_path
    assert_equal [ "#eng does not take what postie sends", "#ops does not take what postie sends", "github to #b" ], rows.map { it.at_css("h3").text }
  end

  test "the wire asks the database as often for 300 failures of a cause as for 3" do
    Event.delete_all # An event without a delivery takes two queries more, for as long as it is among the lines.
    few = queries { 3.times { receive_event(@github, { @deploys => :failed }) } }
    many = queries { 97.times { receive_event(@github, { @deploys => :failed }) } }

    assert_equal few, many
  end

  private
    # What the box says that needs a person, a row each: its sentences, what can be pressed in it, and which of that is filled.
    def rows = css_select(".panel:has(#needs) .list-item")
    def words(row) = row.css(".list-body").map { it.text.squish }
    def pressed(row, look = ".button") = row.css(".list-actions #{look}, .list-actions .menu-item").select { it.name != "summary" && it.ancestors("dialog").none? }.map { it.text.squish }
    def filled = rows.map { |row| pressed(row, ".button-primary") - [ "See the event", "See the events", "Mark as not needed" ] }
    def cause = Cause.unsettled.order(:id).last

    def connect_endpoint(name)
      Connection.create!(source: @github, destination: Destination::Http.create!(name:, url: "http://127.0.0.1:9/a"), transform: Transform.starter("http"))
    end

    # Every event is large here, and a large one has a process of its own, which Linux ends when memory runs out.
    def running_out_of_memory(&block)
      stub_const(Transform, :LARGE_EVENT, 0) do
        stub_const(Transform::Engine, :PROGRAM, "$stdin.read; Process.kill(:KILL, Process.pid)", &block)
      end
    end

    def put_under(delivery, code)
      Cause.delete_all
      delivery.attempts.sole.update!(response_code: code)
      fail_as_postie_does(delivery.reload)
    end

    def queries
      yield
      get wire_path
      queries_of { get wire_path }
    end
end
