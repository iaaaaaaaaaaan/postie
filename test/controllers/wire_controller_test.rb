require "test_helper"
require "test_helpers/delivery_test_helper"
require "test_helpers/press_test_helper"

class WireControllerTest < ActionDispatch::IntegrationTest
  include DeliveryTestHelper, PressTestHelper

  setup do
    sign_in_as users(:one)
    Event.delete_all
    @github, @shop = sources(:github), sources(:shop)
  end

  test "without a source, the wire asks what sends, and one click makes the source" do
    Source.delete_all

    get root_path

    assert_select "h1", "What should postie listen to?"
    assert_select "[aria-current=step]", /What sends/
    assert_select ".shell-place", /No source yet/
    forms = css_select(".beacon-choices form").to_h { [ it.text.squish, it["action"] ] }
    assert_select ".beacon a[href=?]", new_watch_path, "Watch a URL"
    assert_equal Source::Kind::ALL.map(&:title) - [ "Generic webhook" ], forms.keys - [ "Something else" ]

    post forms["Stripe"]
    follow_redirect!
    assert_equal [ "Stripe", "stripe" ], Source.sole.then { [ it.name, it.kind ] }
    assert_select "[role=status]", "Listening for the first webhook from Stripe"

    Source.delete_all
    post forms["Something else"]
    follow_redirect!
    assert_nil Source.sole.kind
    assert_select "[role=status]", "Listening for the first webhook"
    assert_select ".beacon", /In the settings of the service, look for webhooks, and paste this URL there\./
    assert_select "form[action^=?] .menu-item", source_samples_path(Source.sole), Source::Kind::ALL.size
  end

  test "without an event, the wire has the URL of a source, where it goes, and two ways to try it" do
    get root_path(source_id: @github.id)

    assert_select "h1", "Send a webhook here"
    assert_select "[aria-current=step]", /First event/
    assert_equal hook_url(@github.token), css_select(".code-block code").first.text
    assert_select ".beacon", /open Webhooks and click Add webhook\. Paste this URL as the Payload URL/
    assert_match "curl -X POST '#{hook_url(@github.token)}'", css_select(".code-block code").last.text
    assert_select ".beacon form[action=?]", source_samples_path(@github), "Send a sample"
  end

  test "without an event, the wire offers every other service for the source that waits" do
    offered = -> { get(root_path(source_id: @github.id)) && [ css_select("summary").first.text.squish, css_select("form[action^='#{source_kind_path(@github)}'] .menu-item").map { it.text.squish } ] }
    services = Source::Kind::ALL.map(&:title) - [ "Generic webhook" ]

    assert_equal [ "Not GitHub? Pick another service", services - [ "GitHub" ] + [ "Something else" ] ], offered.call
    [ nil, "generic" ].each do |kind|
      @github.update!(kind:)
      assert_equal [ "Pick the service", services ], offered.call
    end
  end

  test "without an event, the wire shows the source that a person made last" do
    newest = Source.create!(name: "jobs", kind: "stripe") # neither the first nor the last by name

    get root_path

    assert_equal hook_url(newest.token), css_select(".code-block code").first.text
  end

  test "the waiting wire has the verify token of a sender that asks for one, and says when the sender checked the URL" do
    @github.update!(kind: "meta")

    get root_path(source_id: @github.id)
    assert_select ".code-block", /Verify token.*#{@github.verify_token}/m
    assert_select ".beacon .alert", 0

    @github.check_url
    get root_path(source_id: @github.id)
    assert_select ".beacon .alert", /Meta checked this URL now\..*The verify token was right/m
  end

  test "the waiting wire says when no service can reach postie" do
    {
      "localhost" => true, "nas" => true, "postie.local" => true, "postie.internal" => true, "postie.home.arpa" => true, "postie.example.com" => false, "local.example.com" => false,
      "postie.lan" => true, "postie.home" => true, "postie.corp" => true, "postie.test" => true, "localhost." => true, "postie.lan." => true, "postie.example.com." => false,
      "lan.example.com" => false, "0.0.0.0" => true, "[::]" => true, "127.0.0.1" => true, "192.168.0.7" => true, "100.101.102.103" => true, "169.254.1.2" => true, "100.1.2.3" => false, "93.184.216.34" => false,
      "[::1]" => true, "[fe80::1]" => true, "[fd00::1]" => true, "[2001:4860:4860::8888]" => false
    }.each do |host, shown|
      get root_path, env: { "HTTP_HOST" => host }

      assert_select ".beacon .alert", count: shown ? 1 : 0, text: /Only this network knows #{Regexp.escape host.delete_suffix(".")}\./
    end
  end

  test "the waiting wire offers only the ways in that the signature check lets through" do
    @github.update!(signature_check: "github")
    get root_path(source_id: @github.id), env: { "HTTP_HOST" => "localhost" }

    assert_select ".beacon .alert", /A sample or a paste works from here, because postie signs them with the secret of the check\./
    assert_select ".beacon", { text: /terminal/, count: 0 }
    assert_select ".beacon form[action=?]", source_samples_path(@github)

    @github.update!(signature_check: "shopify")
    get root_path(source_id: @github.id), env: { "HTTP_HOST" => "localhost" }

    assert_select ".beacon .alert", /postie refuses every webhook until the signature check has a secret, also a sample and a paste\./
    assert_select ".beacon", { text: /terminal/, count: 0 }
    assert_select ".beacon form[action=?]", source_samples_path(@github), count: 0
    assert_select ".beacon form[action=?]", source_pastes_path(@github), count: 0
  end

  test "the first event asks where it goes, and each place leads on with it" do
    Destination.delete_all
    receive_event(@shop, name: "older")
    event = receive_event(@github, name: "push")

    get root_path

    assert_select "[aria-current=step]", /Where it goes/
    assert_equal [ "Where should it go?", "The wire", "Events" ], css_select("h1, h2").map(&:text)
    assert_select ".beacon", /push from github is here.*Where should it go\?/m
    assert_equal Destination.kinds.map { new_destination_path(kind: it.kind) }, css_select(".beacon a").pluck("href")
    assert_select ".wire-idle", { count: 0 }, "the guide says it"

    destination = Destination::Slack.create!(name: "deploys", webhook_url: "http://127.0.0.1:9/a")
    without_mail { get root_path }
    assert_select ".beacon a.button-primary[href=?]", new_connection_path(source_id: event.source_id, destination_id: destination), "deploys"
    assert_select ".beacon a", text: "Mail", count: 0

    destination.delete_later
    without_mail { get root_path }
    assert_select ".beacon a", text: "deploys", count: 0
  end

  test "the first event leaves the room of the line that waited for it, whichever name it gives the source" do
    body = JSON.generate(id: "evt_1", object: "event", type: "invoice.paid")
    Source.destroy_all

    [ { name: Source::FIRST_NAME }, { name: "Shop orders" }, { name: "Stripe", kind: "stripe" } ].each do |attributes|
      [ ->(source) { source.receive(Webhook.new(body:)) }, ->(source) { source.paste(body, by: users(:one)) } ].each do |arrive|
        source = Source.create!(attributes)
        get root_path
        waited = css_select(".beacon-waits [role=status]").text
        arrive.call(source)
        get root_path

        assert_select ".beacon-news [aria-hidden]", waited
        source.destroy!
      end
    end
  end

  test "a first connection offers the event that came before it, and the wire says what becomes of it" do
    connection = connect(@github)
    event = receive_event(@github, name: "push")

    get root_path
    assert_select "[aria-current=step]", /First message/
    assert_select ".beacon", /github is connected to deploys.*Send the first message.*push came before the connection/m
    assert_select ".beacon form[action=?]", event_release_path(event), "Send it now"

    Current.set(actor: users(:one)) { connection.destroy! }
    connection = connect(@github)
    get root_path
    assert_select ".beacon", /The next event from github goes there by itself\./, "that one may have arrived"
    assert_select ".beacon form[action=?]", event_release_path(event), count: 0

    delivery = event.deliveries.create!(connection:)
    get root_path
    assert_select ".beacon", /postie sends push to deploys.*The first message is on its way/m
    assert_select ".beacon-choices", 0

    connection.pause
    get root_path
    assert_select "h1", "The first message waits until you resume"
    connection.resume

    delivery.update!(status: :skipped)
    get root_path
    assert_select ".beacon a[href=?]", edit_destination_path(connection.destination), count: 0
    assert_select ".beacon", /Nothing went to deploys.*left this event out\. Change what is wrong, and then send one more\./m
    assert_select ".beacon a[href=?]", edit_connection_path(connection)

    delivery.update!(status: :failed, last_error: "The transform stopped: no text.")
    find_cause delivery
    get root_path
    assert_select ".beacon", /postie could not send the message.*The transform stopped: no text\./m
    assert_equal [ [ "Edit the connection", edit_connection_path(connection) ] ], css_select(".beacon-choices a").map { [ it.text.squish, it["href"] ] }
  end

  test "a first message that was not taken says why, and leads to the destination and to another try" do
    connection = connect(@github)

    { retrying: "Slack answered 503 Service Unavailable.*deploys did not take the message.*It failed on its side\\. postie tries again by itself", failed: "Slack answered 404 Not Found.*deploys did not take the message.*Nothing is at this URL" }.each do |outcome, reason|
      receive_event(@github, { connection => outcome })
      get root_path

      assert_select ".beacon", /#{reason}/m
      assert_select ".beacon a[href=?]", edit_destination_path(connection.destination), "Edit deploys"
      assert_select ".beacon form[action=?]", *(outcome == :failed ? [ resends_path, "Send it again" ] : [ source_samples_path(@github), "Send a sample" ])
    end
  end

  test "a first message that failed has the place to repair and goes again itself, which leads once somebody changed that place" do
    connection = connect(@github)
    delivery = receive_event(@github, { connection => :failed }).deliveries.sole
    choices = -> { css_select(".beacon-choices .button").map { "#{it.text.squish}#{" *" if it.matches?(".button-primary")}" } }
    get root_path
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
    get root_path
    assert_equal [ "Edit deploys *", "Edit the connection", "Send a sample" ], choices.call, "nothing goes out through what is paused"
    connection.update_columns(paused_at: nil)

    delivery.update!(status: :delivered, delivered_at: Time.current)
    get root_path
    assert_select "h1", "deploys has your first message"
    assert_empty rows, "the scene says it"
  end

  test "another event that failed for the same cause keeps its row while the one of the scene goes again, and after it arrived" do
    connection = connect(@github)
    other, newest = 2.times.map { receive_event(@github, { connection => :failed }).deliveries.sole }
    failed = [ [ "deploys does not take what postie sends", "1 failed" ] ]
    get root_path

    press "Send it again"
    assert_equal [ newest ], Delivery.pending
    follow_redirect!
    assert_select "h1", "The first message is on its way"
    assert_equal failed, rows.map { it.first(2) }
    assert_select ".list-actions button", "Send it again"

    newest.reload.update!(status: :delivered, delivered_at: Time.current)
    get root_path
    assert_select "h1", "deploys has your first message"
    assert_equal failed, rows.map { it.first(2) }

    press "Send it again"
    other.reload.update!(status: :pending)
    get root_path
    assert_equal [ [ "Sending 1 to deploys again", "1 on the way" ] ], rows.map { it.first(2) }

    other.update!(status: :delivered, delivered_at: Time.current)
    get root_path
    assert_equal [ [ "deploys delivers again", "Healthy" ] ], rows.map { it.first(2) }
  end

  test "a connection whose source has sent nothing waits for the next event" do
    receive_event(@shop)
    connect(@github)

    get root_path

    assert_select ".beacon", /The next event from github goes there by itself/
    assert_select ".beacon a[href=?]", source_path(@github), "See its URL"
  end

  test "the wire of a first run shows what a person made or sent, so it has no notice of that" do
    [ Connection, Destination, Source ].each(&:delete_all)
    back = { "Referer" => "http://#{host}/" }

    post sources_path(source: { name: "Stripe", kind: "stripe" })
    assert_no_notice "Listening for the first webhook from Stripe"
    post source_samples_path(Source.sole), headers: back
    assert_no_notice "Where should it go?"

    post destinations_path(kind: "slack", destination: { name: "billing", webhook_url: "http://127.0.0.1:9/a" })
    follow_redirect!
    assert_select "#flash-notice", "Created billing."
    post connections_path(connection: { source_id: Source.sole.id, destination_id: Destination.sole.id, transform: sending("Paid").to_json })
    assert_no_notice "Stripe is connected to billing"
    post event_release_path(Event.sole), headers: back
    assert_no_notice "The first message is on its way"

    post event_release_path(Event.sole), headers: back
    follow_redirect!
    assert_select "#flash-alert", "postie sent this event already."
    post source_samples_path(Source.sole)
    follow_redirect!
    assert_select "#flash-notice", /Sent a sample\./, "the page of the source is no wire"
  end

  test "a notice stays on the wire of a first run when its scene is about something else" do
    receive_event(@github, { connect(@github) => :failed })
    ops = Destination::Slack.create!(name: "ops", webhook_url: "http://127.0.0.1:9/a")
    post connections_path(connection: { source_id: @github.id, destination_id: ops.id, transform: sending("Paid").to_json })
    follow_redirect!
    assert_select "h1", "deploys did not take the message"
    assert_select "#flash-notice", "Created github to ops."
  end

  test "a notice stays on the wire of a first run when the event went to more than the one connection of the scene" do
    event = receive_event(@github)
    connect(@github)
    connect(@github, "ops")
    post event_release_path(event), headers: { "Referer" => "http://#{host}/" }
    follow_redirect!
    assert_select "h1", "The first message is on its way"
    assert_select "#flash-notice", "Sent event #{event.id} to 2 connections."
  end

  test "a notice stays on the wire when it has no scene, because the first source is about to go" do
    receive_event(@github)
    Source.staying.each(&:delete_later)
    post sources_path(source: { name: "Stripe", kind: "stripe" })
    follow_redirect!
    assert_select ".beacon", 0
    assert_select "#flash-notice", "Created Stripe."
  end

  test "a connection made before the first event has a notice, because the waiting wire does not show it" do
    post connections_path(connection: { source_id: @github.id, destination_id: destinations(:deploys).id, transform: sending("Paid").to_json })
    follow_redirect!

    assert_select "h1", "Send a webhook here"
    assert_select "#flash-notice", "Created github to deploys."
  end

  test "a source about to go with every event leaves the first run without a step on the wire, until it is gone" do
    receive_event(@github)
    @github.delete_later

    get root_path
    assert_response :success
    assert_select ".line", /github/
    assert_select ".beacon", 0

    Change.last.update_columns(deletes_at: 1.second.ago)
    Change.last.finish_deletion
    get root_path
    assert_select ".beacon h1", "Send a webhook here"
  end

  test "the wire asks where the event goes that it found, also when its source begins to go while the page is made" do
    Destination.delete_all
    receive_event(@github, name: "push")

    as_partial_starts("wire/_first_place", -> { @github.delete_later }) { get root_path }

    assert_response :success
    assert_select ".beacon", /push from github is here.*Where should it go\?/m
  end

  test "a first run whose event is deleted while its page is read shows its scene, or else the step that is true then" do
    receive_event(@github, { connect(@github) => :failed })
    get root_path
    titles = []

    queries_of { get root_path }.times do |number|
      ActiveRecord::Base.transaction(requires_new: true) do
        ActiveRecord::Base.lease_connection.materialize_transactions
        before_query(number, -> { Event.delete_all }) { get root_path }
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

    get root_path
    assert_select ".progress-step.is-done", 4
    assert_select ".beacon", /Slack answered 200 OK.*deploys has your first message.*Each new event from github goes there by itself/m
    assert_select ".beacon a[href=?]", event_path(event), "See what was sent"
    assert_select ".beacon a", text: "See the URL", count: 0

    @github.delete_later
    get root_path
    assert_select ".beacon", /deploys has your first message/
    assert_select ".beacon", { text: /goes there/, count: 0 }, "github is about to be deleted"
    Change::Undo.new(Change.last, by: users(:one)).run

    event.update!(headers: { "user-agent" => "postie" })
    receive_event(@github, { connection => :failed })
    get root_path
    assert_select ".beacon", /This event was a sample/
    assert_select ".beacon a[href=?]", source_path(@github), "See the URL"

    event.update!(headers: {}, pasted_by: users(:one))
    get root_path
    assert_select ".beacon", /This event was pasted\. For real ones, the sender needs the URL of github\./
    assert_select ".beacon a[href=?]", source_path(@github), "See the URL"

    travel 61.minutes
    get root_path
    assert_select ".beacon", 0
    assert_select "h1", "The wire"
  end

  test "once its connection moved, the first message is still at the place that has it, and each new one goes to the new place" do
    connection = connect(@github, "#ops")
    receive_event(@github, { connection => :delivered }).deliveries.sole.update!(delivered_at: Time.current)
    connection.update!(destination: destinations(:deploys))

    get root_path
    assert_select ".beacon", /#ops has your first message.*Each new event from github goes to deploys by itself from now on\./m
    assert_select ".line-end", /#ops\s+Delivered/
  end

  test "once its connection moved, a first message that was not taken can go to the new place" do
    connection = connect(@github, "#ops")
    delivery = receive_event(@github, { connection => :failed }).deliveries.sole
    connection.update!(destination: destinations(:deploys))

    get root_path
    assert_select ".beacon", /Slack answered 404 Not Found.*#ops did not take the message.*The route moved or is gone\.\s+The connection goes to deploys now\.\s+Edit the connection\s+Send to deploys\s*\z/m
    assert_equal [ [ "Send to deploys" ], [] ], [ css_select(".beacon .button-primary").map { it.text.squish }, rows ]

    connection.pause
    get root_path
    assert_equal [ "Edit the connection", "Send a sample" ], css_select(".beacon-choices .button").map { it.text.squish }, "nothing goes out through what is paused"
    connection.resume

    get root_path
    press "Send to deploys"
    follow_redirect!
    assert_select ".beacon", /postie sends event to deploys/
    assert_select ".line-end", /deploys\s+On its way/
    assert_equal [ delivery ], Delivery.pending
  end

  test "without an event, the wire says when a watched URL brings one, and sends the newest item" do
    watch = watching "A feed"

    get root_path(source_id: watch.source.id)

    assert_select "h1", "The next new item shows up here"
    assert_select "[role=status]", "Watching for the first new item of A feed"
    assert_select "[aria-current=step]", /First event/
    assert_select ".beacon form[action=?]", watch_newest_item_path(watch), "Send the newest item"
    assert_select ".beacon a[href=?]", source_path(watch.source), "URL, checks and more"
    assert_select ".code-block", 0
  end

  test "a first message of a watched URL has the newest item for another try" do
    watch = watching "A feed"
    Event.delete_all
    receive_event(@shop)
    connection = connect(watch.source)

    get root_path
    assert_select ".beacon", /The next event from A feed goes there by itself/
    assert_select ".beacon form[action=?]", watch_newest_item_path(watch), "Send the newest item"
    assert_select ".beacon a[href=?]", source_path(watch.source), "See its checks"

    receive_event(watch.source, { connection => :retrying })
    get root_path
    assert_select ".beacon", /deploys did not take the message/
    assert_select ".beacon form[action=?]", watch_newest_item_path(watch), "Send the newest item"
  end

  test "a line of an item says what it is called and what it says" do
    body = { id: "post-2", title: "Version 2", link: "https://example.com/v2", summary: "Faster." }.to_json
    watching("A feed").source.add Watch::Item.new(id: "post-2", body:)

    get root_path

    assert_select ".line-words", /\AA feed\s+Version 2\s+Faster\.\z/
  end

  test "a watched URL that cannot be read is on the wire and in the navigation" do
    freeze_time
    receive_event(@github)
    watch = watching("Releases", failures: 1, next_look_at: 24.minutes.from_now)
    watch.looks.create!(status: 404, passed: false, note: "Nothing is at this URL. It moved or is gone.")

    get root_path
    assert_equal [ [ "Releases", "Cannot read it", [ "Nothing is at this URL. It moved or is gone.", "postie checks the URL again in 24 min." ], [ [ "See its checks", source_path(watch.source) ] ] ] ], rows

    get sources_path
    assert_equal [ [ root_path(anchor: "needs"), "1 unreadable Show it" ] ], alarms
    assert_select ".shell-place", /Some go nowhere yet/, "the count is on top"

    watch.update!(failures: 0)
    get root_path
    assert_equal [ [], [] ], [ rows, alarms ]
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
    assert_equal [ "github Not connected Send it somewhere" ], css_select(".wire-idle li").map { it.text.squish }
    assert_select ".wire-idle li a[href=?]", new_connection_path(source_id: @github)
    assert_empty rows, "nobody has to do anything about it"

    receive_event(@shop)
    Current.set(actor: users(:one)) { @shop.connections.destroy_all }
    2.times { connect(@shop) }
    get root_path
    assert_equal [ [ "Connection deleted" ], [ "Arrived before its connection" ], [ "Not connected" ] ], lines.map(&:last)

    @github.delete_later
    get root_path
    assert_equal [ "github Not connected" ], css_select(".wire-idle li").map { it.text.squish }, "a connection to what is about to go would be refused"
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
      [ "shop", "2 refused", [ "1 can come in now.", "The newest came now." ], [ [ "See the requests", source_path(@shop) ] ] ],
      [ "github", "1 refused", [ "The body is not JSON in UTF-8.", "The newest came now." ], [ [ "See the requests", source_path(@github) ] ] ]
    ]

    get root_path
    assert_select "h1", "Send a webhook here"
    assert_equal refused, rows

    receive_event(@github, { connect(@github) => :delivered })
    get root_path
    assert_equal refused, rows
  end

  test "what does well has its name, its last hour and a count, and leads to it" do
    quiet, busy, held = connect(@shop, "ops"), connect(@github, "eng"), connect(@github, "deploys")
    2.times { receive_event(@github, { busy => :delivered, held => :skipped }) }
    receive_event(@github, { held => :queued })
    held.destination.update_columns(health: "throttled", next_turn_at: 17.minutes.from_now)

    get root_path

    assert_empty rows
    assert_equal [
      [ edit_connection_path(held), "github to deploys", "3 in the last hour", "Waiting · 1 held sends again in 17 min" ],
      [ edit_connection_path(busy), "github to eng", "2 in the last hour", nil ], [ edit_connection_path(quiet), "shop to ops", "0 in the last hour", nil ]
    ], css_select(".healthy-list > li").map { [ it.at_css("a")["href"], it.at_css("a").text, it.at_css(".healthy-hour > span").text.squish, it.at_css(".healthy-hold")&.text&.squish ] }
    assert_select ".healthy-title", "Healthy in the last hour"

    Delivery.delete_all
    held.destination.update_columns(health: "up", next_turn_at: nil)
    get root_path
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
      -> { eng.update!(bundle_over: 3) && eng.deliveries.update_all(bundle_at: Time.utc(2026, 12, 19, 14, 3)) } => [ nil, "Waiting · 2 held in one message at 14:03 UTC" ],
      -> { destination.update_columns(health: "down", failing_since: Time.utc(2026, 12, 19, 9), last_answer: "503 Service Unavailable") } =>
        [ "Retrying · 2 held eng down since 09:00 UTC. Trying the oldest every 5 minutes. Last answer 503 Service Unavailable.", nil ],
      -> { destination.update_columns(health: "catching_up") } => [ nil, "Catching up · 2 held up to 1 a second" ],
      -> { eng.pause } => [ "Paused · 2 held 2 deliveries wait here, and new events join them, each for up to 90 days.", nil ],
      -> { Delivery.where(connection: eng).delete_all } => [ "Paused New events wait here until you resume, each for up to 90 days.", nil ]
    }.each do |change, (row, beside)|
      change.call
      get root_path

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
    get root_path
    assert_equal [ [ "github to eng", "Retrying · 1 held", [ "Last answer 503 busy in 81 ms, now.", "1 waiting for another try." ], [ [ "See the event", event_path(event) ] ] ] ], rows

    event.deliveries.sole.attempts.create!(sent_at: 8.seconds.ago, duration: 10_000, request_body: "{}", error: "The endpoint did not answer in time.")
    get root_path
    assert_equal "The endpoint did not answer in time. Tried 8 s ago.", rows.sole.third.first
  end

  test "a line says why its event waits, and that it went out with others" do
    travel_to Time.utc(2026, 12, 19, 14)
    eng = connect(@github, "eng")
    eng.update!(bundle_over: 3)
    queued, retrying = receive_event(@github, { eng => :queued }), receive_event(@github, { eng => :retrying })
    destination = eng.destination

    {
      -> { } => [ "eng Queued", "eng Retrying again in 5 min" ],
      -> { Delivery.update_all(next_attempt_at: Time.current) } => [ "eng On its way", "eng Retrying trying now" ],
      -> { destination.update_columns(next_turn_at: 1.second.from_now) } => [ "eng Queued waits its turn, up to 1 a second", "eng Retrying waits its turn, up to 1 a second" ],
      -> { destination.update_columns(next_turn_at: 1.second.ago) } => [ "eng On its way", "eng Retrying waits its turn, up to 1 a second" ],
      -> { destination.update_columns(next_turn_at: Destination::TURN.from_now) } => [ "eng On its way", "eng Retrying waits its turn, up to 1 a second" ],
      -> { Delivery.update_all(next_attempt_at: Time.utc(2026, 12, 19, 14, 3), bundle_at: Time.utc(2026, 12, 19, 14, 3)) } =>
        [ "eng Queued goes out at 14:03 UTC with its burst", "eng Retrying goes out at 14:03 UTC with its burst" ],
      -> { destination.update_columns(health: "throttled", next_turn_at: Time.utc(2026, 12, 19, 14, 17)) } => [ "eng Queued asked postie to wait until 14:17 UTC", "eng Retrying asked postie to wait until 14:17 UTC" ],
      -> { destination.update_columns(health: "down", failing_since: Time.utc(2026, 12, 19, 9)) } => [ "eng Queued down since 09:00 UTC", "eng Retrying down since 09:00 UTC" ],
      -> { destination.update_columns(health: "catching_up", next_turn_at: 1.second.from_now) && Delivery.update_all(next_attempt_at: Time.current) } => [ "eng Queued waits its turn, up to 1 a second", "eng Retrying waits its turn, up to 1 a second" ],
      -> { eng.pause } => [ "eng Paused", "eng Paused" ],
      -> { Delivery.update_all(status: "delivered") } => [ "eng Delivered in one message with others", "eng Delivered in one message with others" ]
    }.each do |change, words|
      change.call
      get root_path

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
      { next_turn_at: 1.second.ago } => "On its way",
      { next_turn_at: 1.second.from_now } => "Queued waits its turn, up to 1 a second",
      { health: "throttled", next_turn_at: Time.utc(2030, 1, 1, 14, 2) } => "Queued asked postie to wait until 01 Jan 14:02 UTC",
      { health: "down", failing_since: Time.utc(2030, 1, 1, 9) } => "Queued down since 01 Jan 09:00 UTC"
    }.each do |change, words|
      connection.destination.update_columns(change)
      get root_path
      assert_equal [ "deploys #{words}" ], lines.sole.last
    end
  end

  test "the wire asks the database as often for 5 connections that hold a burst as for 1" do
    one, five = [ 1, 4 ].map do |count|
      Array.new(count) { |number| connect(@github, "channel #{number}") }.each do |connection|
        connection.update!(bundle_over: 3)
        receive_event(@github, { connection => :queued }).deliveries.sole.update!(bundle_at: 1.minute.from_now)
      end
      get root_path

      queries_of { get root_path }
    end

    assert_select ".healthy-hold", text: /in one message at/, count: 5
    assert_equal one, five
  end

  test "the navigation says that a connection is paused" do
    connect(@github)
    connect(@shop).pause

    get users_path

    assert_select ".shell-place", /Connections\s+Connect\s+1 of 2 paused/
    assert_empty alarms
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
    {
      "451 4.7.1 Come back later" => "451 4.7.1 Come back later", "451-4.7.1 Come back later" => "451 4.7.1 Come back later", "404 page not found\n" => "404 page not found",
      "400: bad thing" => "400 bad thing", "400, bad thing" => "400 bad thing", "400 - bad thing" => "400 bad thing", "410" => "410", "410:" => "410", "4100 is no channel" => "410 4100 is no channel",
      "400 -1 is not a quantity" => "400 -1 is not a quantity", "404 :id not found" => "404 :id not found",
      "400:bad" => "400 bad", "404-not-found" => "404 not-found", "400,missing channel" => "400 missing channel"
    }.each do |response_body, answer|
      delivery.attempts.create!(sent_at: Time.current, duration: 10, request_body: "{}", response_code: response_body.first(3), response_body:)

      get root_path

      assert_select ".line-end-why", answer
    end
  end

  test "six connections that do well are on the wire, those that hold something first, and the rest is a click away" do
    connections = Array.new(8) { |number| connect(@github, "channel #{number}") }
    receive_event(@github, connections.index_with(:delivered))
    receive_event(@github, { connections.last => :queued })
    connections.last.destination.update_columns(health: "throttled", next_turn_at: 1.minute.from_now)

    get root_path

    assert_equal [ 0, 1, 2, 3, 4, 7 ].map { "github to channel #{it}" }, css_select(".healthy-name").map(&:text)
    assert_select ".healthy a[href='#{connections_path}']", "2 more in Connections"
  end

  test "the page of someone who reads it still ends with its last line" do
    Event.insert_all!(Array.new(60) { { source_id: @github.id, headers: {}, body: "1" } })
    last = Event.order(:id).ids[4]

    get root_path, headers: { "X-Wire-Last" => last }

    lines = css_select(".line").pluck("id")
    assert_equal [ 56, "line_event_#{last}" ], [ lines.size, lines.last ]
  end

  test "an older page, and the way back from it, lead to their events and not to the top of the wire" do
    Event.insert_all!(Array.new(260) { { source_id: @github.id, headers: {}, body: "1" } })
    oldest = Event.order(:id).ids[60]

    get root_path(source_id: @github.id, limit: 200)
    assert_equal [ root_path(source_id: @github.id, before: oldest, anchor: "events") ], css_select(".wire-footer a").pluck("href")

    get root_path(source_id: @github.id, before: oldest)
    assert_select "a[href=?]", root_path(source_id: @github.id, anchor: "events"), "Back to the newest"
    assert_select "#events", 1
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
    { attention: 1 } => [ "No event here is in trouble.", "Show every event", {} ]
  }.each do |filters, (title, action, others)|
    test "an empty wire with #{filters.keys.to_sentence} says why, and leads out" do
      receive_event(@github, at: 2.days.ago)

      get root_path(filters)

      assert_select ".empty-state h2", title
      assert_equal [ [ action, root_path(others) ] ], css_select(".empty-state a").map { [ it.text, it["href"] ] }
      assert_select "#events", 1
    end
  end

  test "an empty wire of one source leads to its URL, and says how far back postie can tell" do
    receive_event(@github)

    { 1.day.ago => "No event from this source yet.", 91.days.ago => "No event from this source in the last 90 days." }.each do |created_at, title|
      @shop.update_columns(created_at:)
      get root_path(source_id: @shop.id)

      assert_select ".empty-state h2", title
      assert_select ".empty-state a[href='#{source_path(@shop)}']", "See its URL"
    end
  end

  test "a page of the wire past the oldest event says how long postie keeps one" do
    get root_path(before: receive_event(@github).id)

    assert_select ".empty-state", /There is no older event\..*postie keeps an event for 90 days\./m
  end

  test "a wire whose events are all gone stays the wire, and does not start the first run again" do
    @github.update_columns(created_at: 91.days.ago)
    event = travel_to(91.days.ago) { receive_event(@github) }
    travel_to(86.days.ago) { event.deliveries.create!(connection: connect(@github), status: :delivered, delivered_at: Time.current) }
    Event.expire
    get root_path

    assert_select "h1", "The wire"
    assert_select ".beacon", false
    assert_equal [ "Quiet in the last hour", "github to deploys" ], css_select(".healthy-title, .healthy-name").map { it.text.squish }
    assert_select ".empty-state h2", "No event in the last 90 days"
    assert_select ".empty-state a[href='#{sources_path}']", "See the sources"
    assert_select ".wire-filters", false, "There is nothing to filter."
  end

  test "a wire without an event, a connection or anything that needs a person says only that" do
    @github.update_columns(created_at: 91.days.ago)
    get root_path

    assert_select "h1", "No event in the last 90 days"
    assert_equal [ [ "See the sources", sources_path ] ], css_select("main .button").map { [ it.text, it["href"] ] }
    assert_select ".wire-filters, .page-header", false

    get root_path(choose: 1)
    assert_select "h1", "Send events again"
    assert_select ".empty-state h2", "No event in the last 90 days"

    @github.receive(Webhook.new(body: "{"))
    get root_path
    assert_select "h1", "The wire"
    assert_select ".empty-state h2", "No event in the last 90 days"
  end

  test "the wire filters only by a source that exists" do
    get root_path(source_id: 0)
    assert_response :not_found

    get root_path(source_id: [ @github.id ])
    assert_response :bad_request
  end

  test "the wire reads what became of the messages of all alarmed connections of a source at once" do
    connections = Array.new(5) { connect(@github, "team-#{it}") }
    events = [ :delivered, :skipped, :failed ].map { |outcome| receive_event(@github, connections.index_with { outcome }) }
    Cause.update_all(settled_at: Time.current) # Their rows would leave no room for this one.

    two, five = [ 2, 5 ].map do |count|
      LostField.delete_all
      connections.first(count).each { lose(it, "body.sender.login", event_ids: events.map(&:id)) }
      get root_path
      assert_equal [ "The message to team-0 reads sender.login, so 1 message went out with a blank and 1 event went nowhere. 1 message with a blank did not arrive. " \
        "Choose another field, or a text to use when it is empty." ] * count, css_select(".wire-readers li p").map { it.text.squish }.map { it.sub(/team-\d/, "team-0") }

      queries_of { get root_path }
    end

    assert_equal two, five
  end

  test "a message that is about to go says so where a field is gone, instead of a way to change it" do
    freeze_time
    receive_event(@github)
    lose(connection = connect(@github, "deploys"), "body.number")
    connection.destination.delete_later

    get root_path
    _, _, (_, effect), buttons = rows.sole
    assert_equal "The message to deploys reads number, and has not missed it yet. Choose another field, or a text to use when it is empty. deploys is deleted in 30 s, with 1 connection.", effect
    assert_empty buttons
    assert_select ".list-item [data-controller=countdown]", 1
  end

  test "the wire listens for the first event of a source that stays, and asks what sends when none does" do
    newest, other = [ @github, @shop ].sort_by(&:id).reverse
    newest.delete_later

    get root_path
    assert_select ".beacon h1", "Send a webhook here"
    assert_includes css_select(".beacon").text, hook_url(other.token)
    assert_not_includes css_select(".beacon").text, hook_url(newest.token)

    other.delete_later
    get root_path
    assert_select ".beacon h1", "What should postie listen to?"
  end

  test "a wire with odd filters is the whole wire" do
    event = receive_event(@github)

    get root_path(find: [ "a" ], range: { a: 1 }, before: "x", limit: "-1")

    assert_equal [ event_path(event) ], lines.map(&:first)
  end

  test "a field that is gone says so once for its source, and what each connection makes of it" do
    travel_to Time.utc(2026, 12, 19, 12)
    receive_event(@github)
    eng, deploys, ops, qa = %w[ eng deploys ops qa ].map { connect(@github, it) }
    around = lose(eng, "body.sender", moved_to: "body.actor", fix: { "body.sender.login" => "body.actor.login" })
    moved = lose(eng, "body.sender.login", moved_to: "body.actor.login", fix: { "body.sender.login" => "body.actor.login" })
    gone = lose(deploys, "body.number")
    settled = lose(ops, "body.sender.login", standing: :settled)
    silent = lose(qa, "body.sender.login", standing: :silent)

    get root_path

    assert_equal [ [ "github", "2 fields gone", [ "For about 3 hours, push events have come without sender.login and number, and with actor.login instead." ], [] ] ], rows
    assert_equal [
      "The message to eng reads sender.login, and has not missed it yet. Use actor.login instead",
      "The message to deploys reads number, and has not missed it yet. Choose another field, or a text to use when it is empty. Open the message",
      "The message to ops no longer misses it.",
      "The message to qa no longer reads it, but it sends nothing for these events. Open the message"
    ], css_select(".wire-readers li").map { it.text.squish }
    assert_equal [ edit_connection_path(eng, fix: 1), edit_connection_path(deploys), edit_connection_path(qa) ], css_select(".wire-readers a").pluck("href")

    assert_select "form[action^='/lost_fields']", false, "One press would hide what two messages still miss."
    [ around, moved, gone, silent ].each(&:settled!)
    get root_path
    assert_equal [ [ "github", "Healthy" ] ], rows.map { it.first(2) }
    assert_select "form[action^='/lost_fields'] button[data-turbo-action=replace]", "Got it"
    delete css_select("form[action^='/lost_fields']").sole["action"], headers: { "Referer" => root_url(find: "x"), "Accept" => "text/vnd.turbo-stream.html, text/html" }
    assert_redirected_to root_path(find: "x")
    assert_not_includes [ around, moved, gone, settled, silent ].map { it.reload.closed_at }, nil
    follow_redirect! headers: { "X-Wire-Row" => { id: "changed_shape_source_#{@github.id}", name: "github", at: 0 }.to_query }
    assert_equal [ [ "github", "Healthy", [ "Closed. postie tells you when another field is gone." ], [] ] ], rows, "for the person who pressed"
    get root_path
    assert_empty rows + alarms
  end

  test "a field that one message reads is a row like any other, with the way to repair it" do
    travel_to Time.utc(2026, 12, 19, 12)
    receive_event(@github)
    lose(eng = connect(@github, "eng"), "body.sender.login", moved_to: "body.actor.login", fix: { "body.sender.login" => "body.actor.login" })
    get root_path

    assert_equal [ [ "github", "1 field gone", [ "For about 3 hours, push events have come without sender.login, and with actor.login instead.",
      "The message to eng reads sender.login, and has not missed it yet." ], [ [ "Use actor.login instead", edit_connection_path(eng, fix: 1) ] ] ] ], rows
  end

  test "the navigation counts what needs a person most, once and on top, and leads to the first row that says what to do" do
    failing, missing = connect(@github, "eng"), connect(@github, "deploys")
    receive_event(@github, { missing => :delivered }) # past the first message, whose guide would speak for the next one
    lose(failing, "body.sender")
    lose(failing, "body.sender.login")
    lose(missing, "body.sender.login")
    lose(missing, "body.number")
    lose(connect(@github, "ops"), "body.number", standing: :settled)

    {
      -> { } => "2 fields gone Show them",
      -> { failing.destination.update_columns(health: "down", failing_since: 1.hour.ago) } => "1 down Show it",
      -> { receive_event(@github, { missing => :retrying }) } => "1 retrying Show it",
      -> { watching("Releases", failures: 1) } => "1 unreadable Show it",
      -> { receive_event(@github, { failing => :failed }) } => "1 failed Show it"
    }.each do |change, words|
      change.call
      get users_path

      assert_equal [ [ root_path(anchor: "needs"), words ] ], alarms
      assert_equal "Connections Connect 3 connections", css_select(".shell-place")[1].text.squish
    end

    get root_path
    assert_select "h2#needs", "Needs you"
    assert_equal [ "1 failed", "Cannot read it", "Retrying · 1 held", "2 fields gone" ], rows.map(&:second)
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
      get root_path
      assert_equal elsewhere, alarms, "#{health}, #{"paused, " if paused}#{outcome}"
      assert_operator rows.size, :>=, alarms.size, "#{health}, #{"paused, " if paused}#{outcome} is counted and has no row"
      [ [ health, paused, outcome ], alarms.map(&:last).sole ] if alarms.any?
    end

    assert_equal({
      [ "up", false, :retrying ] => "1 retrying Show it", [ "down", false, nil ] => "1 down Show it", [ "down", false, :queued ] => "1 down Show it", [ "down", false, :retrying ] => "1 retrying Show it",
      **%w[ up throttled down catching_up ].product([ false, true ]).to_h { [ [ *it, :failed ], "1 failed Show it" ] }
    }, counted.to_h)

    # A first run that starts again, because its only sources are about to go.
    Event.delete_all
    connection.update_columns(paused_at: nil)
    connection.destination.update_columns(health: "down", failing_since: 1.hour.ago)
    Source.find_each(&:delete_later)
    get root_path
    assert_select ".beacon h1", "What should postie listen to?"
    assert_equal [ [ [ root_path(anchor: "needs"), "1 down Show it" ] ], [ "github to deploys" ] ], [ alarms, rows.map(&:first) ]
  end

  test "a row tells the person who is in it what became of it, at its place, and nobody else" do
    eng, deploys, paused = %w[ eng deploys paused ].map { connect(@github, it) }
    receive_event(@github, { deploys => :delivered }) # past the first message
    paused.pause
    delivery = receive_event(@github, { eng => :retrying }).deliveries.sole
    row = { id: "wire_connection_#{eng.id}", name: "github to eng", at: 0 }
    get root_path
    assert_equal [ [ "github to eng", "Retrying · 1 held" ], [ "github to paused", "Paused" ] ], rows.map { it.first(2) }
    assert_equal row.values_at(:id, :name), css_select(".list-item").first.then { [ it["id"], it["data-name"] ] }

    delivery.update!(status: :delivered, delivered_at: Time.current)
    get root_path
    assert_equal [ "github to paused" ], rows.map(&:first)
    assert_equal [ [ "github to eng", "Healthy", [ "Events go out as they come." ], [] ], "github to paused" ], rows_in(row).then { [ it.first, it.last.first ] }

    delivery.update!(status: :failed)
    cause = find_cause(delivery).cause
    failed = "eng does not take what postie sends"
    assert_equal [ [ failed, "1 failed" ], [ "github to eng", nil ], [ "github to paused", "Paused" ] ], rows_in({ **row, at: 1 }).map { it.first(2) }
    assert_equal [ "Another row says more: #{failed}." ], rows.second.third

    row = { id: "cause_#{cause.id}", name: "eng", at: 0 }
    cause.dismiss(by: users(:two), failed_until: Time.current)
    assert_equal [ [ "eng", nil, [ "Marked as not needed." ], [] ], "github to paused" ], rows_in(row).then { [ it.first, it.last.first ] }
    receive_event(@github, { eng => :retrying })
    cause.deliveries.update_all(status: "delivered", dismissed_by_id: nil)
    assert_equal [ "eng", nil, [ "Another row says more: github to eng." ], [] ], rows_in(row).first

    gone = { id: "watch_0", name: "<Status>", at: 9 }
    assert_equal [ "<Status>", nil, [ "Nothing here needs you any more." ], [] ], rows_in(gone).last
  end

  test "failures that leave while the wire is read, as after a press on Send, are no error" do
    connection = connect(@github, "eng")
    receive_event(@github, { connection => :delivered }) # past the first message
    2.times { receive_event(@github, { connection => :failed }) }

    { sent: -> { Delivery.failed.update_all(status: "pending") }, deleted: -> { Delivery.delete_all } }.each do |what, leave|
      as_partial_starts("wire/_needs.", leave) { get root_path }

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
    get root_path
    assert_equal 4, rows.size

    queries_of { get root_path }.times do |number|
      ActiveRecord::Base.transaction(requires_new: true) do
        before_query(number, -> { Current.set(actor: users(:one)) { Source.find(@github.id).destroy! } }) { get root_path }
        assert_response :success, "before query #{number}"
        assert_select "h1", 1, "before query #{number}"
        raise ActiveRecord::Rollback
      end
    end
  end

  test "a row that a person is in stays one of the five, however many come before it" do
    deploys, watches = connect(@github, "deploys"), 6.times.map { watching("Feed #{it}", failures: 1) }
    receive_event(@github, { deploys => :delivered }) # past the first message
    receive_event(@github, { deploys => :retrying })
    get root_path
    assert_equal watches.first(5).map(&:name), rows.map(&:first)

    assert_equal [ *watches.first(4).map(&:name), "github to deploys" ], rows_in(id: "wire_connection_#{deploys.id}", name: "github to deploys", at: 4).map(&:first)
    assert_select "summary", "2 more need you"
    assert_equal [ *watches.first(2).map(&:name), "Gone", *watches[2, 2].map(&:name) ], rows_in(id: "watch_0", name: "Gone", at: 2).map(&:first)
    assert_select "summary", "3 more need you"
  end

  test "the navigation says what is happening in each place" do
    connection = connect(@github)
    receive_event(@github, { connection => :failed })

    get users_path

    assert_equal [
      [ root_path, "The wire Wire 1 in the last hour" ], [ connections_path, "Connections Connect 1 connection" ], [ destinations_path, "Destinations Targets 2 destinations" ],
      [ sources_path, "Sources Sources shop goes nowhere yet" ], [ users_path, "Users Users 3 people" ], [ account_path, "Your account Account one@example.com" ]
    ], css_select(".shell-place").map { [ it["href"], it.text.squish ] }
    assert_select ".shell-place[aria-current=page]", count: 1, text: /Users/
  end

  test "the navigation has no alarm while nothing needs a person" do
    receive_event(@github, { connect(@github) => :delivered })

    get root_path

    assert_empty rows + alarms
    assert_select ".shell-place", /1 connection, no trouble/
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

    def watching(name, **attributes)
      Watch.for_new_source(name:, url: "https://example.com/feed.xml", **attributes).tap(&:save!)
    end

    # What the box says that needs a person: a name, a state, the sentences, and what can be pressed.
    def rows
      css_select(".panel:has(#needs) .list-item").map do |row|
        [ row.at_css("h3").text, row.at_css(".badge")&.text, row.css(".list-body").map { it.text.squish }, row.css(".list-actions a").map { [ it.text.squish, it["href"] ] } ]
      end
    end

    # As the page asks for them when a person is in one of them.
    def rows_in(row)
      get root_path, headers: { "X-Wire-Row" => row.to_query }
      rows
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
