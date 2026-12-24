require "test_helper"
require "test_helpers/delivery_test_helper"

class CausesControllerTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper
  include DeliveryTestHelper

  setup do
    sign_in_as users(:one)
    @github = sources(:github)
    @deploys = connect(@github, "#deploys")
    receive_event(@github, { @deploys => :delivered }) # past its first message
  end

  test "the guide of a first run speaks for its message that failed, and a card for the same cause comes with a second failure" do
    Delivery.delivered.delete_all
    receive_event(@github, { connect(@github, "#eng") => :failed })
    receive_event(@github, { @deploys => :failed })
    get root_path

    assert_select ".beacon h1", "#deploys did not take the message"
    assert_equal [ "#eng does not take what postie sends" ], cards.map { it.at_css("h2").text }

    receive_event(@github, { @deploys => :failed })
    get root_path
    assert_select ".beacon h1", "#deploys did not take the message"
    assert_equal [ "#eng does not take what postie sends", "#deploys does not take what postie sends" ], cards.map { it.at_css("h2").text }
    assert_select ".card form button", "Send all 2 again"
  end

  test "the wire has one card for each cause, which says what happened and what to do" do
    travel_to Time.utc(2026, 12, 19, 9, 12)
    3.times { receive_event(@github, { @deploys => :failed }) }
    travel 4.minutes
    receive_event(@github, { connect(@github, "#eng") => :failed })
    get root_path

    assert_equal [ "#deploys does not take what postie sends", "#eng does not take what postie sends" ], cards.map { it.at_css("h2").text }
    assert_equal [
      "3 deliveries failed since 09:12 UTC, the newest 4 min ago.", "Slack answered 404 Not Found. Nothing is at this URL. The route moved or is gone.",
      "Repair it there or in postie. Another try gets the same answer, so postie makes none.", "One goes first. Once it arrived, the other 2 follow, oldest first, up to 1 a second."
    ], cards.first.css(".card-words p").map { it.text.squish }
    assert_equal [ "Send all 3 again", "Edit #deploys", "See the events" ], cards.first.css(".card-actions > .button, .card-actions > form").map { it.text.squish }
    assert_select ".card-actions a[href='#{edit_destination_path(@deploys.destination)}']"
    assert_select ".card-actions a[href=?]", root_path(cause_id: Cause.order(:id).first, anchor: "events"), "See the events"
  end

  test "of several cards, the first one that can send again has the filled button" do
    eng = connect(@github, "#eng")
    [ @deploys, eng ].each { |connection| receive_event(@github, { connection => :failed }) }

    get root_path
    assert_equal [ [ "Send it again" ], [] ], cards.map { |card| card.css(".card-actions > form .button-primary").map { it.text.strip } }

    @deploys.pause
    get root_path
    assert_equal [ [], [ "Send it again" ] ], cards.map { |card| card.css(".card-actions > form .button-primary").map { it.text.strip } }
  end

  test "a card says what each kind of cause is about, and leads to the place of the repair" do
    endpoint = connect_endpoint("Billing API")
    receive_event(@github, { endpoint => :failed }).deliveries.sole.tap { |delivery| put_under(delivery, 401) }
    broken = receive_event(@github, { @deploys => :queued }).deliveries.sole.tap { it.update!(status: :failed, last_error: "The transform stopped: no text.") }
    find_cause(broken)
    get root_path

    assert_equal [ "Billing API refuses postie's credential", "github to #deploys cannot send some events" ], cards.map { it.at_css("h2").text }
    assert_includes cards.last.text.squish, "1 delivery failed now. The transform stopped: no text. Change the connection so that it makes a message of it."
    assert_equal [ edit_connection_path(@deploys), event_path(broken.event) ], cards.last.css(".card-actions > a").map { it["href"] }
  end

  test "an event too large to transform has a card of its own, which offers only what can help" do
    receive_event(@github, { @deploys => :queued }).deliveries.sole.update!(status: :failed, last_error: "The transform stopped: no text.")
    find_cause(Delivery.failed.sole)
    large = stub_const(Transform, :LARGEST_EVENT, 1.kilobyte) { perform_enqueued_jobs { @github.events.create!(headers: {}, body: %({"note":"#{"x" * (2.kilobytes - 11)}"})) } }
    get root_path

    assert_equal [ "github to #deploys cannot send some events", "github to #deploys cannot send events this large" ], cards.map { it.at_css("h2").text }
    assert_equal [ "1 delivery failed now.", "The event is too large to transform. It has 2 KB, and a transform takes up to 1 KB.",
      "The page of the event downloads all of it.", "Another try gets the same result, so postie makes none." ], cards.last.css(".card-words p").map { it.text.squish }
    assert_equal [ event_path(large) ], cards.last.css(".card-actions > a").map { it["href"] }
    assert_match(/No longer needed/, cards.last.at_css(".card-actions").text)
    assert_no_match(/Send|Edit/, cards.last.at_css(".card-actions").text)
    assert_select cards.first, ".card-actions a[href=?]", edit_connection_path(@deploys)

    post cause_check_path(Cause.large.sole)
    assert_equal "Another try gets the same result, so postie makes none.", flash[:alert]
  end

  test "a transform that the server stopped when it ran out of memory has a card that asks for memory, and another try" do
    @deploys.update!(transform: { "mode" => "javascript", "code" => "return { text: 'Deployed' }" })
    stub_const(Transform::Sandbox, :COMMAND, [ RbConfig.ruby, "-e", "$stdin.read; Process.kill(:KILL, Process.pid)" ]) do
      perform_enqueued_jobs { @github.events.create!(headers: {}, body: "{}") }
    end
    get root_path

    assert_equal [ "1 delivery failed now.", "The transform stopped because the server ran out of memory.",
      "Give postie's server more memory, then send it again. postie makes no other try by itself." ], cards.sole.css(".card-words p").first(3).map { it.text.squish }
    assert_select cards.sole, "form button", "Send it again"
  end

  test "a card asks for memory only for the deliveries whose transform the server stopped" do
    @deploys.update!(transform: { "mode" => "javascript", "code" => "throw new Error('No deploy here.')" })
    fail_both = -> do
      perform_enqueued_jobs { @github.events.create!(headers: {}, body: "{}") }
      stub_const(Transform::Sandbox, :COMMAND, [ RbConfig.ruby, "-e", "$stdin.read; Process.kill(:KILL, Process.pid)" ]) do
        perform_enqueued_jobs { @github.events.create!(headers: {}, body: "{}") }
      end
      get root_path
      cards.sole.css(".card-words p")[2].text.squish
    end

    assert_equal "Give postie's server more memory for the delivery that it stopped, and change the connection so that it makes a message of the other one. " \
      "postie makes no other try by itself.", fail_both.call
    assert_equal "Give postie's server more memory for the 2 deliveries that it stopped, and change the connection so that it makes a message of the other 2. " \
      "postie makes no other try by itself.", fail_both.call
  end

  test "a mail server that refuses postie's sign-in leads to where the sign-in is, and not to the destination" do
    mail = Connection.create!(source: @github, destination: Destination::Mail.create!(name: "Ops mail", address: "ops@example.com"), transform: Transform.starter("mail"))
    [ 530, 534, 535, 538 ].each do |code|
      receive_event(@github, { mail => :failed }).deliveries.sole.tap { |delivery| put_under(delivery, code) }
      get root_path

      assert_equal "Ops mail refuses postie's credential", cards.sole.at_css("h2").text
      assert_select ".card-muted", "Whoever runs this server gives postie one that works, with smtp.user_name and smtp.password in its credentials " \
        "and SMTP_AUTHENTICATION in its variables, and starts postie again. Another try with this one gets the same answer, so postie makes none."
      assert_select ".card-actions a[href='#{edit_destination_path(mail.destination)}']", false
      Delivery.where(connection: mail).delete_all
    end
  end

  test "a destination that is down has a card while its deliveries wait" do
    receive_event(@github, { @deploys => :retrying })
    @deploys.destination.update_columns(health: "down", failing_since: Time.utc(2026, 12, 19, 5), last_answer: "503 Service Unavailable", next_turn_at: 5.minutes.from_now)
    Cause.behind(:outage, @deploys.destination)
    travel_to(Time.utc(2026, 12, 19, 9)) { get root_path }

    assert_select ".card.tone-warning h2", "#deploys is down"
    assert_select ".card", /Down since 05:00 UTC\. 1 delivery waits for it\. postie tries the oldest every 5 minutes, and gives up on one 3 days after it came\./
    assert_select ".card", /Its last answer was 503 Service Unavailable\./
    assert_select ".card form button", "Try it now"
    assert_select ".card", { text: /No longer needed/, count: 0 }
    assert_select ".strip-health", /\A\s*Retrying\s+1 held\s*\z/
    assert_select ".shell-need", /\A\s*#deploys\s+1 held\s*\z/, "the same word as its connection"
  end

  test "a check says that others follow only when the check would send them, failed or waiting" do
    deliveries = 3.times.map { receive_event(@github, { @deploys => :retrying }).deliveries.sole }
    @deploys.destination.update_columns(health: "down", failing_since: 1.hour.ago, last_answer: "503 Service Unavailable", next_turn_at: 5.minutes.from_now)
    outage = Cause.behind(:outage, @deploys.destination)
    deliveries.first.update_columns(status: "failed", cause_id: outage.id, last_error: "404 Not Found")

    post cause_check_path(outage)
    follow_redirect!
    assert_select ".card-verdict", "postie is sending one message to #deploys. The others follow once it arrived."
  end

  test "a check of a refusal at a destination that is down says that what waits follows it" do
    refused = receive_event(@github, { @deploys => :failed }).deliveries.sole
    cause = put_under(refused, 404).cause
    2.times { receive_event(@github, { @deploys => :retrying }) }
    @deploys.destination.update_columns(health: "down", failing_since: 1.hour.ago, last_answer: "503 Service Unavailable", next_turn_at: 5.minutes.from_now)

    post cause_check_path(cause)
    follow_redirect!
    assert_select ".card-verdict", "postie is sending one message to #deploys. The others follow once it arrived."
  end

  test "a check at a destination that is down, with one message waiting, says of no others" do
    receive_event(@github, { @deploys => :retrying })
    @deploys.destination.update_columns(health: "down", failing_since: 1.hour.ago, last_answer: "503 Service Unavailable", next_turn_at: 5.minutes.from_now)
    outage = Cause.behind(:outage, @deploys.destination)

    post cause_check_path(outage)
    follow_redirect!
    assert_select ".card-verdict", "postie is sending one message to #deploys."
  end

  test "a destination that is down has no card once nothing waits for it" do
    receive_event(@github, { @deploys => :retrying })
    @deploys.destination.update_columns(health: "down", failing_since: 1.hour.ago, last_answer: "503 Service Unavailable", next_turn_at: 5.minutes.from_now)
    Cause.behind(:outage, @deploys.destination)
    @deploys.pause
    get root_path

    assert_empty cards
    assert_select ".shell-need", false
    assert_select ".strip-health", /Paused\s+1 held/
  end

  test "more than three causes are a list, and their events and card are a click away" do
    causes = 5.times.map { |number| receive_event(@github, { connect(@github, "#team#{number}") => :failed }).deliveries.sole.reload.cause }
    get root_path

    assert_equal 3, cards.size
    assert_select ".cards summary", "2 more with a cause of their own"
    assert_select ".cards-more a[href=?]", root_path(cause_id: causes.last, anchor: "cause_#{causes.last.id}"), "#team4 does not take what postie sends"

    get root_path(cause_id: causes.last)
    assert_includes cards.map { it.at_css("h2").text }, "#team4 does not take what postie sends"
    assert_equal [ causes.last.deliveries.sole.event_id ], css_select(".line-link").map { it["href"][/\d+/].to_i }
  end

  test "an outage in the list leads to its card, though no event failed for it" do
    3.times { |number| receive_event(@github, { connect(@github, "#team#{number}") => :failed }) }
    warehouse = connect(@github, "Warehouse")
    receive_event(@github, { warehouse => :retrying })
    warehouse.destination.update_columns(health: "down", failing_since: 1.hour.ago, next_turn_at: 5.minutes.from_now)
    outage = Cause.behind(:outage, warehouse.destination)
    get root_path
    assert_select ".cards-more a[href=?]", root_path(cause_id: outage, anchor: "cause_#{outage.id}"), "Warehouse is down"

    get root_path(cause_id: outage)
    assert_response :success
    assert_includes cards.map { it.at_css("h2").text }, "Warehouse is down"
    assert_select ".empty-state", /No event failed at Warehouse\./
  end

  test "the words of a card over one failure speak of one" do
    receive_event(@github, { @deploys => :failed })
    get root_path
    assert_select "dialog p", "It counts as failed no longer, and #deploys never gets it. postie keeps the event until it is 90 days old, and you can still send it again from its page."

    post cause_check_path(cause)
    follow_redirect!
    assert_select ".card-verdict", "postie is sending one message to #deploys."
  end

  test "a press sends one message first, and a second press says that it runs already" do
    2.times { receive_event(@github, { @deploys => :failed }) }

    assert_enqueued_with(job: LineJob) { post cause_check_path(cause) } # the next turn of the line of #deploys sends it
    assert_redirected_to root_path
    assert_nil flash[:alert]
    follow_redirect!
    assert_select ".card-verdict", "postie is sending one message to #deploys. The others follow once it arrived."
    assert_select ".card button[disabled]", "Sending one…"

    assert_no_enqueued_jobs { post cause_check_path(cause) }
    assert_equal "A check runs already.", flash[:alert]
  end

  test "a check that failed says why, with its time and that nothing else went out" do
    2.times { receive_event(@github, { @deploys => :failed }) }
    travel_to Time.utc(2026, 12, 19, 14, 3)
    cause.checks.create!(user: users(:one), delivery: Delivery.first, error: "Slack answered 403 Forbidden.", ended_at: Time.current)
    get root_path

    assert_select ".card-verdict", "The check failed at 14:03 UTC. Slack answered 403 Forbidden. Nothing else went out."
    assert_select ".card form button", "Send all 2 again"

    cause.checks.last.update!(error: "The transform stopped: no total for this order")
    get root_path
    assert_select ".card-verdict", "The check failed at 14:03 UTC. The transform stopped: no total for this order. Nothing else went out."
  end

  test "what is on its way says how it goes" do
    2.times { receive_event(@github, { @deploys => :failed }) }
    first, second = Delivery.failed.order(:id).to_a
    Delivery.failed.update_all(status: "pending")
    get root_path
    assert_select ".card.tone-info", /Sending 2 to #deploys again\s+These go out oldest first, up to 1 a second\./

    first.update!(status: :delivered)
    get root_path
    assert_select ".card.tone-info", /Sending 1 to #deploys again\s+This one goes out next\./
    assert second.reload.pending?
  end

  test "what waits for a paused connection is on its strip, and on no card that says it goes out" do
    2.times { receive_event(@github, { @deploys => :failed }) }
    Delivery.failed.update_all(status: "pending")
    @deploys.pause
    get root_path

    assert_empty cards
    assert_select "#strip_connection_#{@deploys.id} .strip-health", /Paused\s+2 held/
  end

  test "a check whose answer got lost says once that the message may be there, and what a repeat does at its kind" do
    endpoint = connect_endpoint("Billing API")
    [ [ @deploys, "Slack" ], [ endpoint, "The endpoint" ] ].each do |connection, who|
      2.times do
        receive_event(@github, { connection => :retrying }).deliveries.sole.tap do |delivery|
          delivery.attempts.sole.update!(response_code: nil, error: "#{who} did not answer in time.")
          delivery.update!(status: :failed, last_error: Delivery::GAVE_UP)
          find_cause(delivery)
        end
      end
      delivery = Delivery.failed.where(connection:).first
      check = cause.checks.create!(user: users(:one), delivery:)
      delivery.attempts.create!(sent_at: Time.current, duration: 10_000, request_body: "{}", error: "#{who} did not answer in time.")
      check.stop("#{who} did not answer in time.")
    end
    get root_path

    slack, http = cards.map { it.text.squish }
    assert_equal 1, slack.scan("may have arrived").size, slack
    assert_match(/The check failed at \d\d:\d\d UTC\. Slack did not answer in time\. It may have arrived all the same, and then Slack shows it twice once it goes again\. Nothing else/, slack)
    assert_equal 1, http.scan("may have arrived").size, http
    assert_includes http, "The endpoint did not answer in time. It may have arrived all the same. It goes again with the same ID, which marks it as a repeat."

    travel 1.second
    cause.checks.create!(user: users(:one), delivery: Delivery.failed.where(connection: endpoint).first)
    travel Delivery::LOST_AFTER + 1.second
    Cause::Check.recover
    get root_path
    assert_equal 1, cards.last.text.scan("may have arrived").size, "a check that postie stopped says it itself"
  end

  test "a check that the destination answered leaves the card to say that the newest failure may have arrived" do
    endpoint = connect_endpoint("Billing API")
    deliveries = 2.times.map do
      receive_event(@github, { endpoint => :retrying }).deliveries.sole.tap do |delivery|
        delivery.attempts.sole.update!(response_code: nil, error: "The endpoint did not answer in time.")
        delivery.update!(status: :failed, last_error: Delivery::GAVE_UP)
        find_cause(delivery)
      end
    end
    check = cause.checks.create!(user: users(:one), delivery: deliveries.first)
    deliveries.first.attempts.create!(sent_at: Time.current, duration: 81, request_body: "{}", response_code: 500, response_body: "")
    check.stop("The endpoint answered 500 Internal Server Error.")
    get root_path

    card = cards.sole.text.squish
    assert_match(/The check failed at \d\d:\d\d UTC\. The endpoint answered 500 Internal Server Error\. Nothing else went out\./, card)
    assert_equal 1, card.scan("may have arrived").size, card
  end

  test "a lone failure whose answer got lost may have arrived also after a check that got an answer" do
    delivery = receive_event(@github, { @deploys => :retrying }).deliveries.sole
    delivery.attempts.sole.update!(response_code: nil, error: "Slack did not answer in time.")
    delivery.update!(status: :failed, last_error: Delivery::GAVE_UP)
    find_cause(delivery)
    check = cause.checks.create!(user: users(:one), delivery:)
    delivery.attempts.create!(sent_at: Time.current, duration: 81, request_body: "{}", response_code: 500, response_body: "")
    check.stop("Slack answered 500 Internal Server Error.")

    get root_path
    card = cards.sole.text.squish
    assert_match(/The check failed at \d\d:\d\d UTC\. Slack answered 500 Internal Server Error\./, card)
    assert_equal 1, card.scan("may have arrived").size, card

    get event_path(delivery.event)
    assert_select "#delivery_#{delivery.id} p", /may have arrived all the same, and then Slack shows it twice/
  end

  test "a check that may have sent its message says so also when a pause or a wait takes the place of its verdict" do
    endpoint = connect_endpoint("Billing API")
    deliveries = [ @deploys, endpoint ].map do |connection|
      receive_event(@github, { connection => :retrying }).deliveries.sole.tap do |delivery|
        delivery.attempts.sole.update!(response_code: 404) unless connection == @deploys
        delivery.update!(status: :failed, last_error: (Delivery::GAVE_UP if connection == @deploys))
        find_cause(delivery)
      end
    end
    deliveries.each { |delivery| delivery.cause.checks.create!(user: users(:one), delivery:).stop(Cause::Check::STOPPED) }
    @deploys.pause
    endpoint.destination.update_columns(health: "throttled", next_turn_at: 1.minute.from_now)
    get root_path

    outage, setup = cards.map { it.text.squish }
    assert_match(/#deploys was down too long.*may have arrived.*github to #deploys is paused/, outage)
    assert_match(/Billing API does not take what postie sends.*may have arrived.*Billing API asked postie to wait/, setup)
    assert_equal [ 1, 1 ], [ outage, setup ].map { it.scan("may have arrived").size }
  end

  test "a card names who started a check after which others failed again" do
    users(:one).update!(full_name: "Avery Stone")
    2.times { receive_event(@github, { @deploys => :failed }) }
    cause.checks.create!(user: users(:one), ended_at: Time.current)
    Delivery.failed.update_all(resent_at: Time.current)
    get root_path

    assert_select ".card-verdict", /\AOne message arrived in the check that Avery Stone \(one@example\.com\) started at \d\d:\d\d UTC, but 2 of the others failed again\.\z/
  end

  test "nothing to press for what is paused or asked to wait" do
    receive_event(@github, { @deploys => :failed })
    @deploys.pause
    get root_path
    assert_select ".card form[action='#{cause_check_path(cause)}']", false
    assert_select ".card-verdict", "github to #deploys is paused, and nothing goes out until someone resumes it."
    assert_select ".card-actions a[href='#{edit_connection_path(@deploys)}']", "See the connection"

    eng = connect(@github, "#eng")
    eng.update!(destination: @deploys.destination)
    receive_event(@github, { eng => :failed })
    eng.pause
    get root_path
    assert_select ".card-verdict", "Every connection of these is paused, and nothing goes out until someone resumes it."
    assert_select ".card-actions a[href='#{connections_path}']", "See the connections"
    eng.destroy

    @deploys.resume
    @deploys.destination.update_columns(health: "throttled", next_turn_at: Time.utc(2030, 1, 1, 14, 2))
    get root_path
    assert_select ".card form[action='#{cause_check_path(cause)}']", false
    assert_select ".card-verdict", "#deploys asked postie to wait until 01 Jan 14:02 UTC. Send it after that."

    assert_no_enqueued_jobs { post cause_check_path(cause) }
    assert_match(/asked postie to wait/, flash[:alert])
  end

  test "letting go counts only what the page showed, and the card leaves" do
    2.times { receive_event(@github, { @deploys => :failed }) }
    get root_path
    until_then = css_select(".card dialog input[name=failed_until]").sole["value"]
    travel 1.second
    late = receive_event(@github, { @deploys => :failed })

    post cause_dismissal_path(cause), params: { failed_until: until_then }
    assert_redirected_to root_path
    assert_equal "2 deliveries of #deploys no longer count as failed.", flash[:notice]
    assert_equal [ late.id ], Delivery.failed.pluck(:event_id)

    get root_path
    assert_select ".card", /1 delivery failed/
    post cause_dismissal_path(cause), params: { failed_until: Time.current.iso8601(6) }
    get root_path
    assert_select ".card, .shell-alarm, .shell-need", false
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
    Delivery.update_all(status: "delivered", delivered_at: Time.current)
    Cause.settle
    receive_event(@github, { connect(@github, "#eng") => :failed })
    cause.dismiss(by: users(:one), failed_until: Time.current)
    get root_path

    assert_equal [ "#deploys delivers again" ], cards.map { it.at_css("h2").text }
    assert_equal "cause_#{arrived.id}", cards.sole["id"]
    assert_equal "1 delivery that had failed arrived. Settled now.", cards.sole.at_css("p").text.squish

    travel 11.minutes
    get root_path
    assert_empty cards
  end

  test "an outage is news when its destination answered again, and says how long it was down only when that was its end" do
    destination = @deploys.destination
    destination.update_columns(health: "down", failing_since: 23.minutes.ago)
    outage = Cause.behind(:outage, destination, since: 23.minutes.ago)
    destination.hear(Delivery.last, Destination::Delivered.new(exchange: nil), Time.current)
    get root_path
    assert_equal [ "#deploys delivers again" ], cards.map { it.at_css("h2").text }
    assert_equal "It was down for 23 min. Settled now.", cards.sole.at_css("p").text.squish

    travel 11.minutes
    gave_up = 2.times.map { receive_event(@github, { @deploys => :retrying }).deliveries.sole.tap { it.update_columns(status: "failed", last_error: Delivery::GAVE_UP) } }
    gave_up.each { find_cause(it) }
    assert_not_equal outage, cause
    travel 1.hour
    gave_up.first.update!(status: :delivered, delivered_at: Time.current)
    post cause_dismissal_path(cause), params: { failed_until: Time.current.iso8601(6) }
    get root_path
    assert_equal "1 delivery that had failed arrived. Settled now.", cards.sole.at_css("p").text.squish

    travel 11.minutes
    receive_event(@github, { @deploys => :retrying }).deliveries.sole.tap { it.update_columns(status: "failed", last_error: Delivery::GAVE_UP) }.then { find_cause(it) }
    travel 1.hour
    post cause_dismissal_path(cause), params: { failed_until: Time.current.iso8601(6) }
    get root_path
    assert_empty cards, "nothing arrived, and a person let it go"
  end

  test "an outage that its connection left is no news, since its destination never answered" do
    receive_event(@github, { @deploys => :retrying }).deliveries.sole.tap { it.update_columns(status: "failed", last_error: Delivery::GAVE_UP) }.then { find_cause(it) }
    travel 3.hours
    @deploys.update!(destination: Destination::Slack.create!(name: "#eng", webhook_url: "http://127.0.0.1:9/b"))
    get root_path

    assert_equal [ "github to #eng has not sent what failed before it came here" ], cards.map { it.at_css("h2").text }
    assert_select ".card", { text: /#deploys delivers again/, count: 0 }
  end

  test "a failure that nobody repaired goes with its event, and that is no news" do
    destination = @deploys.destination
    destination.update_columns(health: "down", failing_since: 3.hours.ago)
    receive_event(@github, { @deploys => :retrying }).deliveries.sole.tap { it.update_columns(status: "failed", last_error: Delivery::GAVE_UP) }.then { find_cause(it) }
    destination.hear(Delivery.last, Destination::Delivered.new(exchange: nil), Time.current)
    get root_path
    assert_equal [ "#deploys was down too long" ], cards.map { it.at_css("h2").text }

    travel 91.days
    sign_in_as users(:one)
    Event.expire
    receive_event(@github, { @deploys => :delivered })
    2.times do
      get root_path
      assert_select "h1", "The wire"
      assert_empty cards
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
    get root_path

    assert_equal [ second ], first.cause.deliveries
    assert_select "h1", "The wire"
    assert_empty cards
    assert_empty Cause.unsettled
  end

  test "a repair leads back to the wire, and any other change to its list" do
    patch destination_path(@deploys.destination), params: { destination: { name: "#deploys" } }
    assert_redirected_to destinations_path

    receive_event(@github, { @deploys => :failed })
    patch destination_path(@deploys.destination), params: { destination: { name: "#deploys" } }
    assert_redirected_to root_path

    patch connection_path(@deploys), params: { connection: { bundle_over: "" } }
    assert_redirected_to connections_path
  end

  test "the navigation names the destination that fails, and the alarm counts what fails first" do
    receive_event(@github, { @deploys => :failed, connect(@github, "#eng") => :retrying })
    get users_path

    assert_select ".shell-need[href='#{root_path(anchor: "cause_#{cause.id}")}']", /\A\s*#deploys\s+1 failed\s*\z/
    assert_equal [ "1 failed Show them" ], css_select(".shell-alarm").map { it.text.squish }
  end

  test "the wire asks the database as often for 300 failures of a cause as for 3" do
    few = queries { 3.times { receive_event(@github, { @deploys => :failed }) } }
    many = queries { 97.times { receive_event(@github, { @deploys => :failed }) } }

    assert_equal few, many
  end

  private
    def cards = css_select(".card")
    def cause = Cause.unsettled.order(:id).last

    def connect_endpoint(name)
      Connection.create!(source: @github, destination: Destination::Http.create!(name:, url: "http://127.0.0.1:9/a"), transform: Transform.starter("http"))
    end

    def put_under(delivery, code)
      Cause.delete_all
      delivery.attempts.sole.update!(response_code: code)
      find_cause(delivery.reload)
    end

    def queries
      yield
      get root_path
      queries_of { get root_path }
    end
end
