require "test_helper"
require "test_helpers/draft_test_helper"
require "test_helpers/delivery_test_helper"
require "test_helpers/press_test_helper"
require "test_helpers/worker_test_helper"

class WireControllerTest < ActionDispatch::IntegrationTest
  include DraftTestHelper
  include DeliveryTestHelper, PressTestHelper, WorkerTestHelper

  setup do
    sign_in_as users(:one)
    Event.delete_all
    @github, @shop = sources(:github), sources(:shop)
  end

  test "without a source, the wire asks what sends, and one click makes the source" do
    Source.delete_all

    get wire_path

    assert_select "h1", "What should postie listen to?"
    assert_select "[aria-current=step]", /What sends/
    forms = css_select(".beacon-choices form").to_h { [ it.text.squish, it["action"] ] }
    assert_equal Source::Kind::ALL.map(&:title) - [ "Generic webhook" ], forms.keys - [ "Something else" ]

    post forms["GitHub"]
    follow_redirect!
    assert_equal [ "GitHub", "github" ], Source.sole.then { [ it.name, it.kind ] }
    assert_select "[role=status]", "Listening for the first webhook from GitHub"

    Source.delete_all
    post forms["Something else"]
    follow_redirect!
    assert_nil Source.sole.kind
    assert_select "[role=status]", "Listening for the first webhook"
    assert_select ".beacon", /In the settings of the service, look for webhooks, and paste this URL there\./
    assert_select "form[action^=?] .menu-item", source_samples_path(Source.sole), Source::Kind::ALL.size
  end

  test "without an event, the wire has the URL of a source, where it goes, and two ways to try it" do
    get wire_path(source_id: @github.id)

    assert_select "h1", "Send a webhook here"
    assert_select "[aria-current=step]", /First event/
    assert_equal hook_url(@github.token), css_select(".code-block code").first.text
    assert_select ".beacon", /open Settings, then Webhooks, and click Add webhook\. Payload URL .* events and select Issue comments, Issues, Pull request reviews, Pull requests, Pushes, Releases and Workflow runs\./
    assert_equal [ "curl", "-X", "POST", hook_url(@github.token), "-H", "content-type: application/json", "-d", %({"hello":"postie"}) ], Shellwords.split(css_select(".code-block code").last.text)
    assert_select ".beacon form[action=?]", source_samples_path(@github), "Send a sample"

    source = Source.create!(name: "GitHub", kind: "github")
    get wire_path(source_id: source.id)
    assert_equal [ hook_url(source.token), source.signing_secret ], css_select(".code-block code").first(2).map(&:text)
    assert_equal [ "Copy Payload URL", "Copy Secret", "Copy the command" ], css_select(".copy-button").pluck("aria-label")
    assert_select ".beacon > p", "GitHub sends a ping at once. It shows up here by itself, as long as GitHub can reach this URL."

    source.change_check("")
    get wire_path(source_id: source.id)
    assert_select ".beacon > p", /as long as the service can reach this URL\. Keep the URL secret/

    source.update!(signature_check: "github")
    source.paste_signing_secret("one that GitHub has")
    get wire_path(source_id: source.id)
    assert_no_match "one that GitHub has", response.body
  end

  test "without an event, the wire offers every other service for the source that waits" do
    offered = -> { get(wire_path(source_id: @github.id)) && [ css_select("summary").first.text.squish, css_select("form[action^='#{source_kind_path(@github)}'] .menu-item").map { it.text.squish } ] }
    services = Source::Kind::ALL.map(&:title) - [ "Generic webhook" ]

    assert_equal [ "Not GitHub? Pick another service", services - [ "GitHub" ] + [ "Something else" ] ], offered.call
    [ nil, "generic" ].each do |kind|
      @github.update!(kind:)
      assert_equal [ "Pick the service", services ], offered.call
    end
  end

  test "without an event, the wire shows the source that a person made last" do
    newest = Source.create!(name: "jobs", kind: "github") # neither the first nor the last by name

    get wire_path

    assert_equal hook_url(newest.token), css_select(".code-block code").first.text
  end

  test "the waiting wire says when the sender checked the URL" do
    @github.update!(kind: "sns")
    get wire_path(source_id: @github.id)
    assert_select ".beacon .alert", 0

    @github.receive(Webhook.new(headers: { "x-amz-sns-message-type" => "SubscriptionConfirmation" }, body: "{}"))
    get wire_path(source_id: @github.id)
    assert_select ".beacon .alert", /Amazon SNS checked this URL now\..*postie did not visit AWS/m
  end

  test "the waiting wire offers only the ways in that the signature check lets through" do
    @github.update!(signature_check: "github")
    get wire_path(source_id: @github.id)

    assert_select ".beacon", { text: /terminal/, count: 0 }
    assert_select ".beacon form[action=?]", source_samples_path(@github)
    assert_select ".beacon form[action=?]", source_pastes_path(@github)
  end

  test "the first event asks where it goes, and each place leads on with it" do
    Destination.delete_all
    receive_event(@shop, name: "older")
    event = receive_event(@github, name: "push")

    get wire_path

    assert_select "[aria-current=step]", /Where it goes/
    assert_equal [ "Where should it go?", "The wire", "Events" ], css_select("h1, h2").map(&:text)
    assert_select ".beacon", /push from github is here.*Where should it go\?/m
    assert_equal Destination.kinds.map { new_destination_path(kind: it.kind) }, css_select(".beacon a").pluck("href")
    assert_select ".wire-idle", { count: 0 }, "the guide says it"

    destination = Destination::Slack.create!(name: "deploys", webhook_url: "http://127.0.0.1:9/a")
    get wire_path
    assert_select ".beacon a.button-primary[href=?]", new_connection_path(source_id: event.source_id, destination_id: destination), "deploys"

    destination.delete_later
    get wire_path
    assert_select ".beacon a", text: "deploys", count: 0
  end

  test "the first event says that it was signed with another secret, while a person has GitHub open" do
    source = Source.create!(name: "GitHub", kind: "github")
    source.receive(Source::GithubSignature.sign(Webhook.new(headers: { "x-github-event" => "ping" }, body: "{}"), "another secret"))

    get wire_path
    assert_select ".beacon > p", "It was signed with another secret, so copy the signing secret to GitHub again."
    assert_select ".beacon > p a[href=?]", source_path(source)
  end

  test "the first event leaves the room of the line that waited for it, whichever name it gives the source" do
    body = JSON.generate(type: "deploy.finished")
    Source.destroy_all

    [ { name: Source::FIRST_NAME }, { name: "Shop orders" }, { name: "GitHub", kind: "github" } ].each do |attributes|
      [ ->(source) { source.receive(Webhook.new(body:)) }, ->(source) { source.paste(body, by: users(:one)) } ].each do |arrive|
        source = Source.create!(attributes)
        get wire_path
        waited = css_select(".beacon-waits [role=status]").text
        arrive.call(source)
        get wire_path

        assert_select ".beacon-news [aria-hidden]", waited
        source.destroy!
      end
    end
  end

  test "a first connection offers the event that came before it, and the wire says what becomes of it" do
    event = receive_event(@github, name: "push")
    connection = connect(@github)

    get wire_path
    assert_select "[aria-current=step]", /First message/
    assert_select ".beacon", /github is connected to deploys.*Send the first message.*push came before the connection/m
    assert_select ".beacon form[action=?]", event_release_path(event), "Send it now"

    event.release
    Current.set(actor: users(:one)) { connection.destroy! }
    connection = connect(@github)
    get wire_path
    assert_select ".beacon", /The next event from github that the connection lets through goes there by itself\./, "that one may have arrived"
    assert_select ".beacon form[action=?]", event_release_path(event), count: 0

    delivery = event.deliveries.create!(connection:)
    get wire_path
    assert_select ".beacon", /postie sends push to deploys.*The first message is on its way/m
    assert_select ".beacon-choices", 0

    connection.pause
    get wire_path
    assert_select "h1", "The first message waits until you resume"
    connection.resume

    delivery.update!(status: :skipped)
    get wire_path
    assert_select ".beacon a[href=?]", edit_destination_path(connection.destination), count: 0
    assert_select ".beacon", /Nothing went to deploys.*left this event out\. Change what is wrong, and then send one more\./m
    assert_select ".beacon a[href=?]", edit_connection_path(connection)

    delivery.update!(status: :failed, last_error: "The transform stopped: no text.")
    fail_as_postie_does delivery
    get wire_path
    assert_select ".beacon", /postie could not send the message.*The transform stopped: no text\./m
    assert_equal [ [ "Edit the connection", edit_connection_path(connection) ] ], css_select(".beacon-choices a").map { [ it.text.squish, it["href"] ] }
  end

  test "a first message that was not taken says why, and leads to the destination and to another try" do
    connection = connect(@github)

    { retrying: "Slack answered 503 Service Unavailable.*deploys did not take the message.*It failed on its side\\. postie tries again by itself", failed: "Slack answered 404 Not Found.*deploys did not take the message.*Nothing is at this URL" }.each do |outcome, reason|
      receive_event(@github, { connection => outcome })
      get wire_path

      assert_select ".beacon", /#{reason}/m
      assert_select ".beacon a[href=?]", edit_destination_path(connection.destination), "Edit deploys"
      assert_select ".beacon form[action=?]", *(outcome == :failed ? [ resends_path, "Send it again" ] : [ source_samples_path(@github), "Send a sample" ])
    end
  end

  test "a first message whose answer got lost may have arrived, and an answer from before is no word about its transform" do
    delivery = receive_event(@github, { connect(@github) => :failed }).deliveries.sole
    delivery.attempts.create!(sent_at: Time.current, duration: 10_000, request_body: "{}", **no_answer)
    get wire_path
    assert_select ".beacon [role=status]", /The message may have arrived in a try that got no answer\. If it is sent again, Slack may show it twice\./

    delivery.update!(last_error: "The transform stopped: no text")
    get wire_path
    assert_select ".beacon h1", "postie could not send the message"
    assert_select ".beacon [role=status]", { text: /did not answer/, count: 0 }
    assert_select ".beacon [role=status]", /The transform stopped: no text\. The message may have arrived in a try that got no answer\./
  end

  test "a first message that failed has the place to repair and goes again itself, which leads once somebody changed that place" do
    connection = connect(@github)
    delivery = receive_event(@github, { connection => :failed }).deliveries.sole
    choices = -> { css_select(".beacon-choices .button").map { "#{it.text.squish}#{" *" if it.matches?(".button-primary")}" } }
    get wire_path
    assert_select ".beacon", /Change what is wrong, and then send it again\./
    assert_equal [ "Edit deploys *", "Send it again" ], choices.call

    patch destination_path(connection.destination), params: { destination: { webhook_url: "http://127.0.0.1:9/b" } }
    follow_redirect!
    assert_select ".beacon [role=status]", /deploys changed since then\. Send it again\./
    assert_select "[id^=flash-]", 0
    assert_equal [ "Edit deploys", "Send it again *" ], choices.call

    press "Send it again"
    assert_equal [ delivery ], Delivery.pending
    assert_no_notice "The first message is on its way"
    assert_empty rows, "the scene says it"

    delivery.reload.update!(status: :failed)
    connection.pause
    get wire_path
    assert_equal [ "Edit deploys *", "Edit the connection", "Send a sample" ], choices.call, "nothing goes out through what is paused"
    connection.update_columns(paused_at: nil)

    delivery.update!(status: :delivered, delivered_at: Time.current)
    get wire_path
    assert_select "h1", "deploys has your first message"
    assert_empty rows, "the scene says it"
  end

  test "another event that failed for the same cause keeps its row while the one of the scene goes again, and after it arrived" do
    connection = connect(@github)
    other, newest = 2.times.map { receive_event(@github, { connection => :failed }).deliveries.sole }
    failed = [ [ "deploys does not take what postie sends", "1 failed" ] ]
    get wire_path

    press "Send it again"
    assert_equal [ newest ], Delivery.pending
    follow_redirect!
    assert_select "h1", "The first message is on its way"
    assert_equal failed, rows.map { it.first(2) }
    assert_select ".list-actions button", "Send it again"

    newest.reload.update!(status: :delivered, delivered_at: Time.current)
    get wire_path
    assert_select "h1", "deploys has your first message"
    assert_equal failed, rows.map { it.first(2) }

    press "Send it again"
    other.reload.update!(status: :pending)
    get wire_path
    assert_equal [ [ "Sending 1 to deploys again", "1 waiting" ] ], rows.map { it.first(2) }

    other.update!(status: :delivered, delivered_at: Time.current)
    get wire_path
    assert_equal [ [ "deploys delivers again", "Healthy" ] ], rows.map { it.first(2) }
  end

  test "a connection whose source has sent nothing waits for the next event" do
    receive_event(@shop)
    connect(@github)

    get wire_path

    assert_select ".beacon", /The next event from github that the connection lets through goes there by itself/
    assert_select ".beacon a[href=?]", source_path(@github), "See its URL"
  end

  test "a notice stays on the wire of a first run when its scene is about something else" do
    receive_event(@github, { connect(@github) => :failed })
    ops = Destination::Slack.create!(name: "ops", webhook_url: "http://127.0.0.1:9/a")
    create_connection(source: @github, destination: ops, transform: sending("Paid"))
    follow_redirect!
    assert_select "h1", "deploys did not take the message"
    assert_select "#flash-notice", "Created github to ops."
  end

  test "a notice stays on the wire of a first run when the event went to more than the one connection of the scene" do
    event = receive_event(@github)
    connect(@github)
    connect(@github, "ops")
    post event_release_path(event), headers: { "Referer" => "http://#{host}#{wire_path}" }
    follow_redirect!
    assert_select "h1", "The first message is on its way"
    assert_select "#flash-notice", "Sent event #{event.id} to 2 connections."
  end

  test "a first run starts again when the source with every event is deleted" do
    receive_event(@github)
    @github.delete_later

    get wire_path
    assert_select ".beacon h1", "Send a webhook here"
    assert_select ".line", false
  end

  test "the events of a deleted source stay until it is gone for good, and nothing else of it does" do
    connection = connect(@github)
    receive_event(@github, { connection => :failed })
    receive_event(@shop, { connect(@shop, "alerts") => :delivered }).deliveries.sole.update!(delivered_at: 1.day.ago)
    @github.receive(Webhook.new(body: "private"))
    @github.delete_later

    get wire_path
    assert_equal [ [ "alerts Delivered" ], [ "Connection deleted" ] ], lines.map(&:last)
    assert_empty rows
    assert_equal [ "shop to alerts" ], css_select(".healthy-name").map(&:text)
    assert_equal [ "", @shop.id.to_s ], css_select("input[name=source_id]").pluck("value")

    get wire_path(source_id: @github)
    assert_redirected_to changes_path(at: @github.change_place)
  end

  test "nothing of a deleted connection or destination needs anybody, and none of its messages can go again" do
    receive_event(@shop, { connect(@shop) => :delivered }) # past the first run
    connection, repaired = connect(@github, "ops"), connect(@github, "eng")
    failed = receive_event(@github, { connection => :failed })
    arrived = receive_event(@github, { repaired => :failed }).deliveries.sole
    arrived.update!(status: :delivered, delivered_at: Time.current)
    lose(connection, "body.number")
    connection.pause

    get wire_path
    assert_equal [ "1 failed", "1 field gone", "Healthy", "Paused" ], rows.map(&:second).sort
    assert_select ".shell-nav", /1 of 3 paused/

    [ connection, repaired.destination ].each(&:delete_later)
    get wire_path
    assert_empty rows
    assert_select ".shell-nav", { text: /paused/, count: 0 }
    assert_select ".wire-idle li", /github\s+Not connected/

    get wire_path(attention: 1)
    assert_empty lines

    get new_resend_path(event_ids: [ failed.id, arrived.event_id ])
    assert_select ".empty-state", /Nothing of this can go again now\./
    assert_select ".list-item", 0
    assert_select "li", /2 events are at no connection/
  end

  test "the wire asks where the event goes that it found, also when its source is deleted while the page is made" do
    Destination.delete_all
    receive_event(@github, name: "push")

    as_partial_starts("wire/_first_place", -> { @github.delete_later }) { get wire_path }

    assert_response :success
    assert_select ".beacon", /push from github is here.*Where should it go\?/m
  end

  test "a first run whose event is deleted while its page is read shows its scene, or else the step that is true then" do
    receive_event(@github, { connect(@github) => :failed })
    get wire_path
    titles = []

    queries_of { get wire_path }.times do |number|
      ActiveRecord::Base.transaction(requires_new: true) do
        ActiveRecord::Base.lease_connection.materialize_transactions
        before_query(number, -> { Event.delete_all }) { get wire_path }
        titles << css_select("h1").text
        raise ActiveRecord::Rollback
      end
    end

    assert_equal [ "Send a webhook here", "deploys did not take the message" ], titles.uniq
  end

  test "the wire says that the first message arrived, for an hour" do
    connection = connect(@github)
    event = receive_event(@github, { connection => :delivered })
    event.deliveries.sole.update!(delivered_at: Time.current)

    get wire_path
    assert_select ".progress-step.is-done", 4
    assert_select ".beacon", /Slack answered 200 OK.*deploys has your first message.*Each new event from github that the connection lets through goes there by itself/m
    assert_select ".beacon a[href=?]", event_path(event), "See what was sent"
    assert_select ".beacon a", text: "See the URL", count: 0

    event.update!(headers: { "user-agent" => "postie" })
    receive_event(@github, { connection => :failed })
    get wire_path
    assert_select ".beacon", /This event was a sample/
    assert_select ".beacon a[href=?]", source_path(@github), "See the URL"

    event.update!(headers: {}, pasted_by: users(:one))
    get wire_path
    assert_select ".beacon", /This event was pasted\. For real ones, the sender needs the URL of github\./
    assert_select ".beacon a[href=?]", source_path(@github), "See the URL"

    travel 61.minutes
    get wire_path
    assert_select ".beacon", 0
    assert_select "h1", "The wire"
  end

  test "once its connection moved, the first message is still at the place that has it, and each new one goes to the new place" do
    connection = connect(@github, "#ops")
    receive_event(@github, { connection => :delivered }).deliveries.sole.update!(delivered_at: Time.current)
    connection.update!(destination: destinations(:deploys))

    get wire_path
    assert_select ".beacon", /#ops has your first message.*Each new event from github that the connection lets through goes to deploys by itself from now on\./m
    assert_select ".line-end", /#ops\s+Delivered/
  end

  test "once its connection moved, a first message that was not taken can go to the new place" do
    connection = connect(@github, "#ops")
    delivery = receive_event(@github, { connection => :failed }).deliveries.sole
    connection.update!(destination: destinations(:deploys))

    get wire_path
    assert_select ".beacon", /Slack answered 404 Not Found.*#ops did not take the message.*paste the URL\.\s+The connection goes to deploys now\.\s+Edit the connection\s+Send to deploys\s*\z/m
    assert_equal [ [ "Send to deploys" ], [] ], [ css_select(".beacon .button-primary").map { it.text.squish }, rows ]

    connection.pause
    get wire_path
    assert_equal [ "Edit the connection", "Send a sample" ], css_select(".beacon-choices .button").map { it.text.squish }, "nothing goes out through what is paused"
    connection.resume

    get wire_path
    press "Send to deploys"
    follow_redirect!
    assert_select ".beacon", /postie sends event to deploys/
    assert_select ".line-end", /deploys\s+Queued/
    assert_equal [ delivery ], Delivery.pending
  end

  test "a line says what the event was, where it came from and what became of it" do
    freeze_time
    eng, deploys = connect(@github, "eng"), connect(@github, "deploys")
    body = { action: "opened", pull_request: { title: "<b>Retry</b>" } }.to_json
    name = "pull_request · opened"
    skipped = receive_event(@github, { eng => :skipped }, at: "2026-12-11 12:00:01 UTC")
    event = receive_event(@github, { eng => :delivered, deploys => :retrying }, body:, name:)
    failed = receive_event(@github, { eng => :queued, deploys => :failed }, body:, name:)
    failed.deliveries.last.update!(last_error: Delivery::GAVE_UP)

    get wire_path

    clock = Time.current.utc.strftime("%T")
    assert_equal [
      [ event_path(failed), clock, "github pull_request · opened <b>Retry</b>", [ "eng Queued", "deploys Failed postie gave up after 3 days · 404 no_service" ] ],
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

    get wire_path

    assert_equal [ [ "Arrived before its connection" ], [ "Not connected" ] ], lines.map(&:last)
    assert_equal [ "github Not connected Send it somewhere" ], css_select(".wire-idle li").map { it.text.squish }
    assert_select ".wire-idle li a[href=?]", new_connection_path(source_id: @github)
    assert_empty rows, "nobody has to do anything about it"

    receive_event(@shop)
    Current.set(actor: users(:one)) { @shop.connections.destroy_all }
    2.times { connect(@shop) }
    get wire_path
    assert_equal [ [ "Connection deleted" ], [ "Arrived before its connection" ], [ "Not connected" ] ], lines.map(&:last)
    assert_select ".wire-idle li", /github\s+Not connected/

    @github.delete_later
    get wire_path
    assert_select ".wire-idle", false
  end

  test "a line of an event that was refused first says so" do
    receive_event(@github, at: 5.minutes.ago, refused_at: 3.hours.ago)

    get wire_path

    assert_select ".line-note", "Let in, sent 3 h ago"
  end

  test "a line tells a repeat, and what came by an old URL or secret, from the others" do
    eng = connect(@github, "eng")
    receive_event(@github, { eng => :delivered }, sender_id: "1", old_url_id: 1, old_secret_id: 2)
    repeat = receive_event(@github, sender_id: "1")
    receive_event(@github, { eng => :delivered }, sender_id: "1").update!(sent_at: Time.current)

    get wire_path

    notes = css_select(".line").first(3).map { |line| [ line.css(".line-note").map(&:text), line.at_css(".line-bead svg")["aria-label"], line.css(".line-end").map { it.text.squish } ] }
    assert_equal [
      [ [ "Repeat, sent anyway" ], "Delivered", [ "eng Delivered" ] ],
      [ [], "Repeat", [ "A repeat, not sent again" ] ],
      [ [ "Old URL", "Old secret" ], "Delivered", [ "eng Delivered" ] ]
    ], notes

    repeat.update!(sent_at: Time.current)
    get wire_path
    assert_select ".line-end", text: "A repeat, not sent again", count: 0
  end

  test "the wire says what postie refused, and leads to it" do
    @github.receive(Webhook.new(body: "note=1"))
    2.times { @shop.receive(Webhook.new(request_method: "GET", body: "")) }
    @shop.refused_requests.first.update!(passes: true)
    refused = [
      [ "shop", "2 refused", [ "1 can come in now.", "The newest came now." ], [ [ "See the requests", source_path(@shop) ] ] ],
      [ "github", "1 refused", [ "The body is not JSON in UTF-8.", "The newest came now." ], [ [ "See the requests", source_path(@github) ] ] ]
    ]

    get wire_path
    assert_select "h1", "Send a webhook here"
    assert_equal refused, rows

    receive_event(@github, { connect(@github) => :delivered })
    get wire_path
    assert_equal refused, rows
  end

  test "what does well has its name, its last hour and a count, and leads to it" do
    quiet, busy, held = connect(@shop, "ops"), connect(@github, "eng"), connect(@github, "deploys")
    2.times { receive_event(@github, { busy => :delivered, held => :skipped }) }
    receive_event(@github, { held => :queued })
    held.destination.update_columns(health: "throttled", next_turn_at: 17.minutes.from_now)

    get wire_path

    assert_empty rows
    assert_equal [
      [ edit_connection_path(held), "github to deploys", "3 in the last hour", "Waiting · 1 held sends again in 17 min" ],
      [ edit_connection_path(busy), "github to eng", "2 in the last hour", nil ], [ edit_connection_path(quiet), "shop to ops", "0 in the last hour", nil ]
    ], css_select(".healthy-list > li").map { [ it.at_css("a")["href"], it.at_css("a").text, it.at_css(".healthy-hour > span").text.squish, it.at_css(".healthy-hold")&.text&.squish ] }
    assert_select ".healthy-title", "Healthy in the last hour"

    Delivery.delete_all
    held.destination.update_columns(health: "up", next_turn_at: nil)
    get wire_path
    assert_select ".healthy-title", "Quiet in the last hour"
  end

  test "a connection says in words what it holds and why, in a row when it waits for a person or another try, and else beside its last hour" do
    travel_to Time.utc(2026, 12, 19, 14)
    eng = connect(@github, "eng")
    { eng => :queued, connect(@github, "ops") => :delivered }.then { |outcomes| 2.times { receive_event(@github, outcomes) } }
    destination = eng.destination

    {
      -> { } => [ nil, nil ],
      -> { destination.update_columns(next_turn_at: 1.second.from_now) } => [ nil, "Waiting · 2 held up to 1 a second" ],
      -> { destination.update_columns(health: "down", failing_since: Time.utc(2026, 12, 19, 9), last_answer: "503 Service Unavailable") } =>
        [ "Retrying · 2 held eng down since 09:00 UTC. Trying the oldest every 5 minutes. Last answer 503 Service Unavailable.", nil ],
      -> { destination.update_columns(health: "catching_up") } => [ nil, "Catching up · 2 held up to 1 a second" ],
      -> { eng.pause } => [ "Paused · 2 held 2 deliveries wait here, and new events join them, each for up to 30 days.", nil ],
      -> { Delivery.where(connection: eng).delete_all } => [ "Paused New events wait here until you resume, each for up to 30 days.", nil ]
    }.each do |change, (row, beside)|
      change.call
      get wire_path

      assert_equal [ row, beside ], [
        rows.find { it.first == "github to eng" }&.then { |_, state, words| [ state, *words ].join(" ") },
        css_select(".healthy-list > li").find { it.at_css("a").text == "github to eng" }&.at_css(".healthy-hold")&.text&.squish
      ]
    end
  end

  test "a connection that is tried again has a row with the last answer, once, and leads to the event" do
    freeze_time
    connection = connect(@github, "eng")
    receive_event(@github, { connection => :delivered }) # past the first message, whose guide would speak for this one
    event = receive_event(@github, { connection => :retrying })
    connection.destination.update_columns(last_answer: "503 Service Unavailable")
    get wire_path
    assert_equal [ [ "github to eng", "Retrying · 1 held", [ "Last answer 503 busy in 81 ms, now.", "1 waiting for another try." ], [ [ "See the event", event_path(event) ] ] ] ], rows

    event.deliveries.sole.attempts.create!(sent_at: 8.seconds.ago, duration: 10_000, request_body: "{}", error: "The endpoint did not answer in time.")
    get wire_path
    assert_equal "The endpoint did not answer in time. Tried 8 s ago.", rows.sole.third.first
  end

  test "a line says why its event waits" do
    travel_to Time.utc(2026, 12, 19, 14)
    eng = connect(@github, "eng")
    queued, retrying = receive_event(@github, { eng => :queued }), receive_event(@github, { eng => :retrying })
    destination = eng.destination

    {
      -> { } => [ "eng Queued", "eng Retrying again in 5 min" ],
      -> { Delivery.update_all(next_attempt_at: Time.current) } => [ "eng Queued", "eng Retrying" ],
      -> { destination.update_columns(next_turn_at: 1.second.from_now) } => [ "eng Queued", "eng Retrying" ],
      -> { queued.deliveries.sole.claim } => [ "eng Queued", "eng Retrying" ],
      -> { destination.update_columns(health: "throttled", next_turn_at: Time.utc(2026, 12, 19, 14, 17)) } => [ "eng Queued asked postie to wait until 14:17 UTC", "eng Retrying asked postie to wait until 14:17 UTC" ],
      -> { destination.update_columns(health: "down", failing_since: Time.utc(2026, 12, 19, 9)) } => [ "eng Queued down since 09:00 UTC", "eng Retrying down since 09:00 UTC" ],
      -> { destination.update_columns(health: "catching_up", next_turn_at: 1.second.from_now) } => [ "eng Queued", "eng Retrying" ],
      -> { eng.pause } => [ "eng Paused", "eng Paused" ],
      -> { Delivery.update_all(status: "delivered") } => [ "eng Delivered", "eng Delivered" ]
    }.each do |change, words|
      change.call
      get wire_path

      assert_equal({ event_path(queued) => words.first, event_path(retrying) => words.last }, lines.to_h { |href, *, ends| [ href, ends.sole ] })
      assert_equal css_select(".line-end .badge").map { it.text.squish }, css_select(".line-bead svg").map { it["aria-label"] }
    end
  end

  test "a line of an event that waits while its connection moved says how it goes at the new place" do
    freeze_time
    connection = Connection.create!(source: @github, destination: Destination::Http.create!(name: "ledger", url: "http://127.0.0.1:9/a"), transform: Transform.starter("http"))
    receive_event(@github, { connection => :retrying })
    connection.update!(destination: destinations(:deploys), transform: sending("Paid"))

    {
      { next_turn_at: 1.second.from_now } => "Queued",
      { health: "throttled", next_turn_at: Time.utc(2030, 1, 1, 14, 2) } => "Queued asked postie to wait until 01 Jan 14:02 UTC",
      { health: "down", failing_since: Time.utc(2030, 1, 1, 9) } => "Queued down since 01 Jan 09:00 UTC"
    }.each do |change, words|
      connection.destination.update_columns(change)
      get wire_path
      assert_equal [ "deploys #{words}" ], lines.sole.last
    end
  end

  test "the wire asks the database as often for many events as for one" do
    one, three = [ 1, 2 ].map do |rounds|
      rounds.times do |number|
        receive_event(Source.create!(name: "lonely #{rounds} #{number}"))
        ends = %w[ eng ops ].map { connect(@github, "#{it} #{rounds} #{number}") }
        receive_event(@github, ends.index_with(:delivered)).deliveries.first.update!(resent_at: Time.current, resent_by: users(:one))
      end
      get wire_path

      queries_of { get wire_path }
    end

    assert_equal one, three
  end

  test "the wire asks the database as often for 5 connections that hold something as for 1" do
    one, five = [ 1, 4 ].map do |count|
      Array.new(count) { |number| connect(@github, "channel #{number}") }.each do |connection|
        connection.destination.update_columns(next_turn_at: 1.minute.from_now)
        2.times { receive_event(@github, { connection => :queued }) }
      end
      get wire_path

      queries_of { get wire_path }
    end

    assert_select ".healthy-hold", text: /2 held/, count: 5
    assert_equal one, five
  end

  test "the navigation says that a connection is paused" do
    connect(@github)
    connect(@shop).pause

    get users_path

    assert_select ".shell-place", /Connections\s+Connect\s+1 of 2 paused/
    assert_empty alarms

    receive_event(@github, { connect(@github, "eng") => :failed })
    get users_path
    assert_select ".shell-place", /1 of 3 paused/, "also while something fails"
  end

  test "a line says in one sentence why there was no answer" do
    errors = [ "The endpoint did not answer in time.", "The request to 10.0.0.9 failed. Failed to open TCP connection to 10.0.0.9:443 (Connection refused)" ]
    errors.each do |error|
      delivery = receive_event(@github, { connect(@github, "eng") => :queued }).deliveries.sole
      delivery.attempts.create!(sent_at: 1.minute.ago, duration: 10, request_body: "{}", error:)
      delivery.update!(status: :failed, last_error: Delivery::GAVE_UP)
    end

    get wire_path

    assert_equal [
      "postie gave up after 3 days · The request to 10.0.0.9 failed",
      "postie gave up after 3 days · The endpoint did not answer in time"
    ], css_select(".line-end-why").map(&:text)
  end

  test "six connections that do well are on the wire, those that hold something first, and the rest is a click away" do
    connections = Array.new(8) { |number| connect(@github, "channel #{number}") }
    receive_event(@github, connections.index_with(:delivered))
    receive_event(@github, { connections.last => :queued })
    connections.last.destination.update_columns(health: "throttled", next_turn_at: 1.minute.from_now)

    get wire_path

    assert_equal [ 0, 1, 2, 3, 4, 7 ].map { "github to channel #{it}" }, css_select(".healthy-name").map(&:text)
    assert_select ".healthy a[href='#{connections_path}']", "2 more in Connections"
  end

  test "an older page, and the way back from it, lead to their events and not to the top of the wire" do
    Event.insert_all!(Array.new(260) { { source_id: @github.id, headers: {}, body: "1" } })
    oldest = Event.order(:id).ids[60]

    get wire_path(source_id: @github.id, limit: 200)
    assert_select "a[href=?]", wire_path(source_id: @github.id, before: oldest, anchor: "events"), "Show older events"

    get wire_path(source_id: @github.id, before: oldest)
    assert_select "a[href=?]", wire_path(source_id: @github.id, anchor: "events"), "Back to the newest"
    assert_select "#events", 1
  end

  test "the filters keep each other, and start again from the newest" do
    receive_event(@github)

    get wire_path(source_id: @github.id, find: "a", range: "day", limit: 100)

    assert_select "form[action='#{wire_path}'][method=get]" do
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
    { attention: 1 } => [ "No event here is in trouble.", "Show every event", {} ]
  }.each do |filters, (title, action, others)|
    test "an empty wire with #{filters.keys.to_sentence} says why, and leads out" do
      receive_event(@github, at: 2.days.ago)

      get wire_path(filters)

      assert_select ".empty-state h2", title
      assert_equal [ [ action, wire_path(others) ] ], css_select(".empty-state a").map { [ it.text, it["href"] ] }
      assert_select "#events", 1
    end
  end

  test "a search that looked through everything says no more than that it found nothing" do
    receive_event(@github)

    get wire_path(find: "needle")

    assert_select ".empty-state h2", "No event here has “needle”."
    assert_select ".empty-state-body", 0
  end

  test "a search that finds nothing says what postie did not look through" do
    3.times { receive_event(@github, body: { rest: "a" * 64.kilobytes }.to_json) }

    stub_const(Wire, :SEARCHED, 2) { get wire_path(find: "needle") }

    newest = "postie looked through the newest 2 events."
    too_large = "postie did not search 2 payloads over 64 KB."
    assert_select ".empty-state-body", "#{newest} #{too_large}"
  end

  test "an empty wire of one source leads to its URL, and says how far back postie can tell" do
    receive_event(@github)

    { 1.day.ago => "No event from this source yet.", 31.days.ago => "No event from this source in the last 30 days." }.each do |created_at, title|
      @shop.update_columns(created_at:)
      get wire_path(source_id: @shop.id)

      assert_select ".empty-state h2", title
      assert_select ".empty-state a[href='#{source_path(@shop)}']", "See its URL"
    end
  end

  test "a page of the wire past the oldest event says how long postie keeps one" do
    get wire_path(before: receive_event(@github).id)

    assert_select ".empty-state", /There is no older event\..*postie keeps an event for 30 days\./m
  end

  test "a wire whose events are all gone stays the wire, and does not start the first run again" do
    @github.update_columns(created_at: 31.days.ago)
    event = travel_to(31.days.ago) { receive_event(@github) }
    travel_to(26.days.ago) { event.deliveries.create!(connection: connect(@github), status: :delivered, delivered_at: Time.current) }
    Event.expire
    get wire_path

    assert_select "h1", "The wire"
    assert_select ".beacon", false
    assert_equal [ "Quiet in the last hour", "github to deploys" ], css_select(".healthy-title, .healthy-name").map { it.text.squish }
    assert_select ".empty-state h2", "No event in the last 30 days"
    assert_select ".empty-state a[href='#{sources_path}']", "See the sources"
    assert_select ".wire-filters", false, "There is nothing to filter."
  end

  test "a wire without an event, a connection or anything that needs a person says only that" do
    @github.update_columns(created_at: 31.days.ago)
    get wire_path

    assert_select "h1", "No event in the last 30 days"
    assert_equal [ [ "See the sources", sources_path ] ], css_select("main .button").map { [ it.text, it["href"] ] }
    assert_select ".wire-filters, .page-header", false

    get wire_path(choose: 1)
    assert_select "h1", "Send events again"
    assert_select ".empty-state h2", "No event in the last 30 days"

    @github.receive(Webhook.new(body: "{"))
    get wire_path
    assert_select "h1", "The wire"
    assert_select ".empty-state h2", "No event in the last 30 days"
  end

  test "the wire filters only by a source that exists" do
    get wire_path(source_id: 0)
    assert_response :not_found

    get wire_path(source_id: [ @github.id ])
    assert_response :bad_request
  end

  test "the wire listens for the first event of a source that stays, and asks what sends when none does" do
    newest, other = [ @github, @shop ].sort_by(&:id).reverse
    newest.delete_later

    get wire_path
    assert_select ".beacon h1", "Send a webhook here"
    assert_includes css_select(".beacon").text, hook_url(other.token)
    assert_not_includes css_select(".beacon").text, hook_url(newest.token)

    other.delete_later
    get wire_path
    assert_select ".beacon h1", "What should postie listen to?"
  end

  test "a wire with odd filters is the whole wire" do
    event = receive_event(@github)

    get wire_path(find: [ "a" ], range: { a: 1 }, before: "x", limit: "-1")

    assert_equal [ event_path(event) ], lines.map(&:first)
  end

  test "a field that is gone says since when, for which events and what became of the messages, until a person closes it" do
    travel_to Time.utc(2026, 12, 19, 12)
    receive_event(@github)
    eng, deploys = connect(@github, "eng"), connect(@github, "deploys")
    lose(eng, "body.sender.login", topics: %w[ push star ], since: 3.hours.ago)
    lose(eng, "body.number", since: 2.days.ago)
    lose(deploys, "body.sender.login", topics: [ nil ], since: 3.hours.ago)
    found = ->(event, *had) { event.tap { it.deliveries.sole.update_columns(fields_found: { "body.sender.login" => false, "body.number" => false, **had.index_with(true) }) } }
    found.(receive_event(@github, { eng => :delivered }, topic: "push", at: 3.days.ago))
    %w[ push star ].each { |topic| found.(receive_event(@github, { eng => :delivered }, topic:, at: 1.hour.ago)) }
    found.(receive_event(@github, { eng => :delivered }, topic: "push", at: 1.hour.ago), "body.sender.login") # and no number
    newest = %i[ skipped failed ].map { |outcome| found.(receive_event(@github, { eng => outcome }, topic: "push", at: 1.hour.ago)) }.last
    found.(receive_event(@github, { eng => :delivered }, topic: "star"), "body.sender.login")
    Cause.update_all(settled_at: Time.current) # Its row is not what this is about.

    get wire_path

    assert_equal [
      [ "github to eng", "2 fields gone", [ "For about 3 hours, push and star events have come without sender.login. For 2 days, push events have come without number.",
        "3 messages went out without them, 1 message failed, and postie skipped 1 event." ], [ [ "Open the message", edit_connection_path(eng, event_id: newest.id) ] ] ],
      [ "github to deploys", "1 field gone", [ "For about 3 hours, events have come without sender.login." ], [ [ "Open the message", edit_connection_path(deploys) ] ] ]
    ], rows

    button = css_select(".list-item form[action^='#{lost_fields_path}']").first
    assert_equal "replace", button.at_css("button")["data-turbo-action"]
    delete button["action"], headers: { "Referer" => wire_url(find: "x"), "Accept" => "text/vnd.turbo-stream.html, text/html" }
    assert_redirected_to wire_path(find: "x")
    follow_redirect!
    assert_equal [ deploys.name ], rows.map(&:first)
  end

  test "the wire counts the messages that went without a field at once for all connections" do
    connections = Array.new(5) { connect(@github, "team-#{it}") }
    3.times { receive_event(@github, connections.index_with { :delivered }, topic: "push") }
    Delivery.update_all(fields_found: { "body.sender.login" => false, "body.number" => false })

    two, five = [ 2, 5 ].map do |count|
      LostField.delete_all
      connections.first(count).each { |connection| %w[ body.sender.login body.number ].each { lose(connection, it, topics: [ "push", nil ]) } }
      get wire_path
      assert_equal [ "3 messages went out without them." ] * count, rows.map { it.third.last }

      queries_of { get wire_path }
    end

    assert_equal two, five
  end

  test "the navigation counts what needs a person most, once and on top, and leads to the first row that says what to do" do
    failing, missing = connect(@github, "eng"), connect(@github, "deploys")
    receive_event(@github, { missing => :delivered }) # past the first message, whose guide would speak for the next one
    lose(failing, "body.sender.login")
    lose(missing, "body.sender.login")
    lose(missing, "body.number")
    lose(connect(@github, "ops"), "body.number", closed_at: Time.current)

    {
      -> { } => "2 fields gone Show them",
      -> { failing.destination.update_columns(health: "down", failing_since: 1.hour.ago) } => "1 down Show it",
      -> { receive_event(@github, { missing => :retrying }) } => "1 retrying Show it",
      -> { receive_event(@github, { failing => :failed }) } => "1 failed Show it"
    }.each do |change, words|
      change.call
      get users_path

      assert_equal [ [ wire_path(anchor: "needs"), words ] ], alarms
    end

    get wire_path
    assert_select "h2#needs", "Needs you"
    assert_equal [ "1 failed", "Retrying · 1 held", "1 field gone", "2 fields gone" ], rows.map(&:second)
  end

  test "whatever state a connection is in, the navigation counts only what has a row on the wire, on every page" do
    receive_event(@shop, { connect(@shop) => :delivered }) # past the first run
    connection = connect(@github)
    states = %w[ up throttled down catching_up ].product([ false, true ], [ nil, :queued, :retrying, :failed ])

    counted = states.filter_map do |health, paused, outcome|
      Delivery.where(connection:).delete_all
      Cause.delete_all
      receive_event(@github, { connection => outcome }.compact.presence || {})
      connection.update_columns(paused_at: (Time.current if paused))
      connection.destination.update_columns(health:, failing_since: (1.hour.ago if health == "down"), next_turn_at: (5.minutes.from_now unless health == "up"))
      Cause.behind(:outage, connection.destination) if health == "down"

      get users_path
      elsewhere = alarms
      get wire_path
      assert_equal elsewhere, alarms, "#{health}, #{"paused, " if paused}#{outcome}"
      assert_operator rows.size, :>=, alarms.size, "#{health}, #{"paused, " if paused}#{outcome} is counted and has no row"
      [ [ health, paused, outcome ], alarms.map(&:last).sole ] if alarms.any?
    end

    assert_equal({
      [ "up", false, :retrying ] => "1 retrying Show it", [ "down", false, nil ] => "1 down Show it", [ "down", false, :queued ] => "1 down Show it", [ "down", false, :retrying ] => "1 retrying Show it",
      **%w[ up throttled down catching_up ].product([ false, true ]).to_h { [ [ *it, :failed ], "1 failed Show it" ] }
    }, counted.to_h)

    connection.update_columns(paused_at: nil)
    connection.destination.update_columns(health: "down")
    Cause.behind(:outage, connection.destination)
    receive_event(@github, { connection => :queued })
    @github.delete_later
    get wire_path
    assert_equal [ [], [] ], [ alarms, rows ], "nothing of a deleted source counts"
  end

  test "failures that leave while the wire is read, as after a press on Send, are no error" do
    connection = connect(@github, "eng")
    receive_event(@github, { connection => :delivered }) # past the first message
    2.times { receive_event(@github, { connection => :failed }) }

    { sent: -> { Delivery.failed.send_again(by: users(:one)) }, deleted: -> { Delivery.delete_all } }.each do |what, leave|
      as_partial_starts("wire/_needs.", leave) { get wire_path }

      assert_response :success, what
      assert_equal [ [ "eng does not take what postie sends", "2 failed" ] ], rows.map { it.first(2) }
      Delivery.where.not(cause: nil).update_all(status: "failed")
    end
  end

  test "a source that is deleted while the wire is read, with all that is its own, is no error at any moment" do
    receive_event(@shop, { connect(@shop) => :delivered }) # past the first message
    eng, deploys, ops = %w[ eng deploys ops ].map { connect(@github, it) }
    receive_event(@github, { eng => :retrying, deploys => :failed, ops => :queued })
    lose(ops, "body.number")
    @github.receive(Webhook.new(body: "note=1"))
    get wire_path
    assert_equal 4, rows.size

    queries_of { get wire_path }.times do |number|
      ActiveRecord::Base.transaction(requires_new: true) do
        before_query(number, -> { delete_for_good(Source.find(@github.id)) }) { get wire_path }
        assert_response :success, "before query #{number}"
        assert_select "h1", 1, "before query #{number}"
        raise ActiveRecord::Rollback
      end
    end
  end

  test "the navigation leads to each place, and says who is signed in" do
    get users_path

    assert_equal [
      [ wire_path, "The wire Wire" ], [ connections_path, "Connections Connect" ], [ destinations_path, "Destinations Targets" ],
      [ sources_path, "Sources Sources" ], [ users_path, "Users Users" ], [ account_path, "Your account Account one@example.com" ]
    ], css_select(".shell-place").map { [ it["href"], it.text.squish ] }
    assert_select ".shell-place[aria-current=page]", count: 1, text: /Users/
  end

  test "while postie sends nothing, the wire says so first, and calls no connection healthy" do
    create_queue_tables
    travel_to Time.utc(2026, 12, 19, 12, 36)
    deploys, eng = connect(@github), connect(@github, "eng")
    receive_event(@github, { deploys => :failed, eng => :delivered })
    waiting = receive_event(@github, { eng => :queued }).deliveries.sole
    waiting.update_columns(next_attempt_at: Time.current)
    start_worker
    travel 4.minutes
    get wire_path
    assert_equal [ "deploys does not take what postie sends" ], rows.map(&:first)
    assert_select ".healthy", /github to eng/

    SolidQueue::Process.delete_all
    get wire_path
    assert_equal [
      "postie is not sending",
      "1 waiting",
      [
        "Its background jobs have stopped. Restart postie on its server, or ask whoever runs it. " \
          "The messages then go out by themselves, and none is lost.",
        "The oldest has waited since 12:36 UTC."
      ],
      []
    ], rows.first
    alarm = [ [ wire_path(anchor: "needs"), "1 waiting Show it" ] ]
    assert_equal alarm, alarms
    assert_select ".healthy", 0

    get users_path
    assert_equal alarm, alarms
  end

  test "while postie sends nothing, neither what was settled nor what was resumed is healthy" do
    create_queue_tables
    deploys, eng, paused = connect(@github), connect(@github, "eng"), connect(@github, "paused").tap(&:pause)
    receive_event(@github, { deploys => :delivered }, at: 1.day.ago)
    receive_event(@github, { deploys => :failed })
    arrive Delivery.failed
    receive_event(@github, { eng => :queued }).deliveries.sole.update_columns(next_attempt_at: 2.minutes.ago)
    paused.resume
    get wire_path
    assert_equal [ "postie is not sending" ], rows.map(&:first)

    start_worker
    get wire_path
    assert_equal [ "deploys delivers again", "github to paused" ], rows.map(&:first)
  end

  test "the navigation has no alarm while nothing needs a person" do
    receive_event(@github, { connect(@github) => :delivered })

    get wire_path

    assert_empty rows + alarms
  end

  test "an event is at home on the wire" do
    get event_path(receive_event(@github))

    assert_select ".shell-place[aria-current=page]", count: 1, text: /The wire/
  end

  private
    def assert_no_notice(words)
      follow_redirect!
      assert_select ".beacon", /#{Regexp.escape words}/
      assert_select "[id^=flash-]", 0
    end

    # What the box says that needs a person: a name, a state, the sentences, and what can be pressed.
    def rows
      css_select(".panel:has(#needs) .list-item").map do |row|
        [ row.at_css("h3").text, row.at_css(".badge")&.text, row.css(".list-body").map { it.text.squish }, row.css(".list-actions a").map { [ it.text.squish, it["href"] ] } ]
      end
    end

    def alarms = css_select(".shell-alarm").map { [ it["href"], it.text.squish ] }

    def lines
      css_select(".line").map { |line| [ line.at_css("a")["href"], line.at_css("time").text, line.at_css(".line-words").text.squish, line.css(".line-end").map { it.text.squish } ] }
    end

    # The page has chosen what it shows by then.
    def as_partial_starts(partial, action, &)
      as_starts("render_partial.action_view", ->(payload) { action.call if payload[:identifier].include?(partial) }, &)
    end
end
