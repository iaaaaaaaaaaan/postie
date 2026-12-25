require "test_helper"
require "test_helpers/delivery_test_helper"
require "test_helpers/endpoint_test_helper"

# What a person sees and hears after each click that postie answers with a notice. A page that shows what came of it has
# the notice only for a screen reader.
class NoticesOnPagesTest < ActionDispatch::IntegrationTest
  include DeliveryTestHelper, EndpointTestHelper

  setup do
    sign_in_as users(:one)
    @github, @deploys = sources(:github), destinations(:deploys)
    @connection = Connection.create!(source: @github, destination: @deploys, transform: sending("Hello"))
    receive_event(@github, { @connection => :delivered }).deliveries.sole.update!(delivered_at: 2.hours.ago)
  end

  test "each notice says which record it is about, or that no page shows it" do
    lines = Dir["app/**/*.{rb,erb}", base: Rails.root].flat_map { |file| Rails.root.join(file).readlines.map { "#{file}: #{it.strip}" } }

    assert_empty lines.grep(/\bnotice:(?! :)|\bflash(\.now)?(\[:notice\]|\.notice\b)/).grep_v(/\babout:/), "Give each of these an `about:`, as NoticesHelper says."
  end

  test "the page of a source shows what is new or other there" do
    assert_shown("Created web shop.", /web shop.*Added just now by one@example\.com/) { post sources_path(source: { name: "web shop", kind: "github" }) }
    assert_shown("Saved web store.", /web store.*Renamed just now by one@example\.com/) { patch source_path(Source.last, source: { name: "web store", kind: "github" }) }
    assert_shown("Saved web store.", /Kind changed just now by one@example\.com/) { patch source_path(Source.last, source: { name: "web store", kind: "trello" }) }
    assert_shown("Replaced the URL of github. The old one works for 1 day more.", /URL replaced just now by one@example\.com.*Old URL.*Works until/) { patch source_token_path(@github), params: { keep: "day" } }
    assert_shown("The old URL stopped working.", /Old URL stopped just now by one@example\.com/) { delete source_retired_credential_path(@github, @github.retired_credentials.sole) }

    assert_shown("postie checks signatures now.", /Signature checks turned on just now by one@example\.com/) { patch source_signature_check_path(@github), params: { source: { signature_check: "github" } } }
    assert_shown("Made a new secret. The old one works for 1 day more.", /Signing secret replaced just now by one@example\.com/) { post source_signing_secret_path(@github), params: { keep: "day" } }
    assert_shown("The old secret stopped working.", /Old secret stopped just now by one@example\.com/) { delete source_retired_credential_path(@github, @github.retired_credentials.sole) }
    assert_shown("postie does not check signatures now.", /Signature checks turned off just now by one@example\.com/) { patch source_signature_check_path(@github), params: { source: { signature_check: "" } } }

    shop = sources(:shop).tap { it.update!(signature_check: "stripe") }
    assert_shown("Saved the secret.", /Signing secret saved just now by one@example\.com/) { patch source_signing_secret_path(shop), params: { source: { signing_secret: "whsec_1" } } }
    assert_shown("Saved the secret. The old one stopped working.", /Signing secret replaced just now by one@example\.com/) { patch source_signing_secret_path(shop), params: { source: { signing_secret: "whsec_2" }, keep: "none" } }

    assert_shown("Sent Trello's check. postie answered 200.", /URL check.*Passed.*The check came just now, and postie answered 200\./) { post source_url_checks_path(Source.create!(name: "Board", kind: "trello")) }

    assert_undo_shown shop, source_path(shop)
  end

  test "the page of what is about to go says that instead of its last change, so a change has its notice" do
    orders = Destination::Http.create!(name: "orders", url: "https://api.example.com/orders")
    [ @github, orders ].each(&:delete_later)

    assert_notice("Saved GitHub main.") { patch source_path(@github, source: { name: "GitHub main", kind: "github" }) }
    assert_notice("Replaced the signing secret of orders.") { patch destination_signing_secret_path(orders) }
  end

  test "the page of a source does not show at once what came in, what went out and what was refused, so the notice does" do
    @github.update!(signature_check: "github")
    @github.receive(Webhook.new(body: "{}"))

    assert_notice("postie has this secret already.") { 2.times { patch source_signing_secret_path(sources(:shop).tap { it.update!(signature_check: "stripe") }), params: { source: { signing_secret: "whsec_1" }, keep: "none" } } }
    assert_notice(/\ASent a sample\. It is event \d+\.\z/) { post source_samples_path(@github) }
    assert_notice("Sent one with a wrong signature. postie answered 401 and kept no event.") { post source_samples_path(@github, forged: 1) }
    @github.update!(signature_check: nil)
    assert_notice(/\ALet \d requests? in, oldest first\.\z/) { post source_admission_path(@github) }
    assert_notice(/\ASent event \d+ to 1 connection\.\z/) { post event_release_path(repeat), headers: from(source_path(@github)) }
    connect(@github, "ops")
    assert_notice(/\ASent event \d+ to 2 connections\.\z/) { post event_release_path(repeat), headers: from(source_path(@github)) }
  end

  test "the page of a watched URL shows its setup, and not at once the event of its newest item" do
    site = start_endpoint { [ 200, {}, [ [ { id: 1, title: "Deploy 1" } ].to_json ] ] }

    assert_shown("Created Releases.", /Releases.*Added just now by one@example\.com/) { post watches_path, params: { watch: { name: "Releases", url: site.url, every: "30", sign_in: "none" } } }
    assert_shown("Saved Releases.", /Time between checks changed just now by one@example\.com/) { patch watch_path(Watch.sole), params: { watch: { every: "15" } } }
    assert_notice(/\AMade an event of the newest item\. It is event \d+\.\z/) { post watch_newest_item_path(Watch.sole) }
    assert_undo_shown Watch.sole.source, source_path(Watch.sole.source)
  end

  test "the page of a destination shows its new secret, and not that it was saved for the first time" do
    assert_notice("Created orders.") { post destinations_path(kind: "http", destination: { name: "orders", url: "https://api.example.com/orders" }) }
    assert_equal edit_destination_path(Destination.last), path

    assert_shown("Replaced the signing secret of orders.", /Signing secret replaced by one@example\.com now/) { patch destination_signing_secret_path(Destination.last) }
    assert_undo_shown @deploys, edit_destination_path(@deploys)
  end

  test "a list can be too long to show a new or changed row at once, and does not say of a row that it came back" do
    assert_notice("Created eng.") { post destinations_path(kind: "slack", destination: { name: "eng", webhook_url: "http://127.0.0.1:9/a" }) }
    assert_notice("Updated alerts.") { patch destination_path(Destination.last), params: { destination: { name: "alerts" } } }
    assert_notice("Created shop to deploys.") { post connections_path(connection: { source_id: sources(:shop).id, destination_id: @deploys.id, transform: sending("Paid").to_json }) }
    assert_notice("Updated shop to deploys.") { patch connection_path(Connection.last), params: { connection: { bundle_over: "5", bundle_within: "60" } } }

    { @github => sources_path, @deploys => destinations_path, @connection => connections_path }.each do |thing, list|
      assert_notice("Deleting #{thing.name}.") { delete polymorphic_path(thing) }
      assert_equal list, path
      assert_select "#flash-notice form[method=post][action=?] button", change_undo_path(Change.last), "Undo"
      assert_select "#flash-notice [hidden] [data-controller=countdown]", 1, "it goes once that is too late"
      assert_notice("#{thing.name} stays, and lost nothing.") { post change_undo_path(Change.last), headers: from(list) }
      assert_select "#flash-notice button", false
      assert_equal list, path
    end

    assert_notice("Added zoe@example.com.") { post users_path, params: { user: { email_address: "zoe@example.com" } } }
    zoe = User.find_by!(email_address: "zoe@example.com")
    assert_notice("Saved the handles of zoe@example.com.") { patch user_handles_path(zoe), params: { user: { handles_attributes: { 0 => { kind: "slack", name: "U012AB3CD" } } } } }
    assert_notice("Deactivated zoe@example.com.") { post user_deactivation_path(zoe) }
    assert_notice("Reactivated zoe@example.com.") { delete user_deactivation_path(zoe) }
  end

  test "the log shows what came back at the change, and the page of a connection has no such line" do
    patch source_path(@github, source: { name: "GitHub main", kind: "github" })
    renamed = Change.last
    assert_shown("Undid “Renamed by one@example.com” on GitHub main.", /Undone by one@example\.com now/) { post change_undo_path(renamed), headers: from(changes_path) }
    assert_undo_shown @github, changes_path, /Undone by one@example\.com now/

    @connection.delete_later
    assert_notice("github to deploys stays, and lost nothing.") { post change_undo_path(Change.last), headers: from(edit_connection_path(@connection)) }
  end

  test "the page of an event shows what starts where a person clicked, and not at once a new row at its end" do
    held = repeat
    assert_shown("Sent event #{held.id} to 1 connection.", /A person sent it anyway at .*Queued/) { post event_release_path(held), headers: from(event_path(held)) }
    ops = connect(@github, "ops")
    held = repeat
    assert_shown("Sent event #{held.id} to 2 connections.", /A person sent it anyway at .*deploys Queued.*ops On its way/) { post event_release_path(held), headers: from(event_path(held)) }

    failed, arrived = receive_event(@github, { @connection => :failed, ops => :delivered }).deliveries.order(:id)
    again = ->(**chosen) { post resends_path, params: { event_id: failed.event_id, **chosen } }
    assert_shown("Sending 1 delivery again.", /Queued.*one@example\.com sent it again at/) { again.(again: failed.id) }
    assert_notice("Sending 1 delivery again.") { again.(second: arrived.id) }
    failed.reload.update!(status: "failed")
    arrived = receive_event(@github, { @connection => :delivered }).deliveries.sole
    assert_notice("Sending 2 deliveries again, oldest first.") { again.(again: failed.id, second: arrived.id) }
  end

  test "the wire shows what nobody needs any more, and not at once what goes out again, what a person repaired and what is new" do
    failed = 4.times.map { receive_event(@github, { @connection => :failed }).deliveries.sole }
    failed.last.update!(last_error: "The transform stopped: no text.")
    find_cause failed.last

    assert_notice("Updated deploys.") { patch destination_path(@deploys), params: { destination: { name: "deploys" } } }
    assert_equal root_path, path
    assert_notice("Updated github to deploys.") { patch connection_path(@connection), params: { connection: { bundle_over: "" } } }
    assert_equal root_path, path

    assert_notice("Sending 1 delivery again.") { post resends_path, params: { again: failed.first.id } }
    assert_notice("Sending 1 delivery again.") { post resends_path, params: { second: Delivery.delivered.sole.id } }
    assert_notice("Sending 1 delivery again. 1 is not as you saw it any more, so postie left it alone.") { post resends_path, params: { again: "#{failed.first.id} #{failed.third.id}" } }
    assert_shown("1 delivery of deploys no longer counts as failed.", /Not needed/) { post cause_dismissal_path(failed.second.reload.cause), params: { failed_until: Time.current.iso8601(6) } }

    assert_notice("Password link sent (if a user with that email address exists).") { post passwords_path(email_address: "two@example.com") and follow_redirect! }
    without_sso do
      assert_notice("Password has been set.") { patch password_path(users(:two).password_reset_token, user: { password: "a-long-password", password_confirmation: "a-long-password" }) and follow_redirect! }
    end
    assert_equal root_path, path

    # The first source goes with its events, so the wire has no scene for the new one.
    Delivery.delete_all
    Source.staying.each(&:delete_later)
    assert_notice("Created Stripe.") { post sources_path(source: { name: "Stripe", kind: "stripe" }) }
    assert_equal root_path, path
    assert_select ".beacon", false
  end

  test "each scene of a first run says its one thing itself, once, and all else has a notice" do
    [ Event, Connection, Destination, Source ].each(&:delete_all)
    site = start_endpoint { [ 200, {}, [ [ { id: 1, title: "Deploy 1" } ].to_json ] ] }

    assert_notice("Created billing.") { post destinations_path(kind: "slack", destination: { name: "billing", webhook_url: "http://127.0.0.1:9/a" }) }
    assert_said("Created Deploys.", "Watching for the first new item of Deploys") { post watches_path, params: { watch: { name: "Deploys", url: site.url, every: "30", sign_in: "none" } } }
    assert_notice("Saved Deploys.") { patch watch_path(Watch.sole), params: { watch: { every: "15" } } }
    assert_said("Made an event", "Deploy 1 from Deploys is here") { post watch_newest_item_path(Watch.sole), headers: from(root_path) }
    assert_notice("Created eng.") { post destinations_path(kind: "slack", destination: { name: "eng", webhook_url: "http://127.0.0.1:9/b" }) }
    assert_select "h1", "New connection"

    [ Event, Source ].each(&:delete_all)
    assert_said("Created Stripe.", "Listening for the first webhook from Stripe") { post sources_path(source: { name: "Stripe", kind: "stripe" }) }
    stripe = Source.sole
    assert_notice("Created ops.") { post destinations_path(kind: "slack", destination: { name: "ops", webhook_url: "http://127.0.0.1:9/c" }) }
    stripe.update!(signature_check: "stripe")
    assert_notice("postie checks no signatures now, because that check was for another service.") { patch source_kind_path(stripe, source: { kind: "github" }), headers: from(root_path) }
    patch source_kind_path(stripe, source: { kind: "stripe" }), headers: from(root_path)
    assert_said("of what you pasted", "invoice.paid from Stripe is here") { post source_pastes_path(stripe), params: { paste: { text: { id: "evt_1", object: "event", type: "invoice.paid" }.to_json } }, headers: from(root_path) }
    assert_said("Created Stripe to billing.", "Stripe is connected to billing") { post connections_path(connection: { source_id: stripe.id, destination_id: Destination.first.id, transform: sending("Paid").to_json }) }
    assert_said("Sent event", "postie sends invoice.paid to billing") { post event_release_path(Event.sole), headers: from(root_path) }
  end

  test "the scene of a message that is on its way, arrived or failed says that of its own event and delivery" do
    Delivery.delete_all
    sample = -> { post source_samples_path(@github), headers: from(root_path) }
    again = -> { post resends_path, params: { again: Delivery.last.id } }

    assert_said("Sent a sample.", "postie sends push to deploys", &sample)
    assert_said("Sent a sample.", "Slack answered 404 Not Found") { sample.call && answer(404) }
    assert_said("Sending 1 delivery again.", "postie sends push to deploys", &again)
    answer 404
    assert_notice("Sending 1 delivery again.") { again.call && answer(404) }
    assert_select "h1", "deploys did not take the message", "It looks as it did before the click."
    assert_said("Sending 1 delivery again.", "Slack answered 200 OK") { again.call && answer(200) }

    Delivery.delete_all
    assert_said("Sent a sample.", "Slack answered 200 OK") { sample.call && answer(200) }
  end

  test "what goes out or is let go below a scene has its notice, because the scene hides it from view" do
    Delivery.delete_all
    older, newest = 2.times.map { receive_event(@github, { @connection => :failed }).deliveries.sole }

    assert_notice("Sending 1 delivery again.") { post resends_path, params: { again: older.id } }
    assert_select "h1", "deploys did not take the message"
    older.reload.update!(status: "failed")
    assert_notice("Sending 2 deliveries again, oldest first.") { post resends_path, params: { again: "#{older.id} #{newest.id}" } }
    assert_select "h1", "The first message is on its way"

    newest.reload.update!(status: "delivered", delivered_at: Time.current)
    find_cause older.reload.tap { it.update!(status: "failed") }
    assert_notice("Sending 1 delivery again.") { post resends_path, params: { second: newest.id } }
    assert_select "h1", "deploys has your first message"
    assert_notice("1 delivery of deploys no longer counts as failed.") { post cause_dismissal_path(older.reload.cause), params: { failed_until: Time.current.iso8601(6) } }
  end

  private
    def from(page) = { "Referer" => "http://#{host}#{page}" }

    # An event with the id of the one before, so it waits for a person.
    def repeat
      2.times.map { @github.receive(Webhook.new(headers: { "x-github-event" => "push", "x-github-delivery" => "72d3162e" }, body: "{}")) }.last
    end

    # What became of the newest message.
    def answer(code)
      arrived = code == 200
      Delivery.last.tap do |delivery|
        delivery.attempts.create!(sent_at: Time.current, duration: 81, request_body: "{}", response_code: code, response_body: arrived ? "ok" : "no_service")
        delivery.update!(status: arrived ? "delivered" : "failed", delivered_at: (Time.current if arrived))
        find_cause delivery unless arrived
      end
    end

    # The page shows it, and only a screen reader has the notice.
    def assert_shown(words, expected)
      yield
      follow_redirect!

      assert_match expected, seen
      assert_not_includes seen, words
      assert_equal 1, heard.count(words), "It is announced once: #{heard}"
      assert_select "[id^=flash-]:not(.visually-hidden)", false
    end

    def assert_undo_shown(thing, page, expected = /“Deleted by .+” undone (by one@example\.com now|just now by one@example\.com)/)
      thing.delete_later
      assert_shown("#{thing.name} stays, and lost nothing.", expected) { post change_undo_path(Change.last), headers: from(page) }
      assert_equal page, path
    end

    # Everyone has the notice, because the page does not show it.
    def assert_notice(words)
      yield
      follow_redirect!

      assert_select "[id^=flash-]:not(.visually-hidden)[role=status] .alert-title", words
      assert_select "[id^=flash-]", 1
    end

    # The scene says it in its live line, so there is no notice, and nothing is announced twice.
    def assert_said(words, expected)
      yield
      follow_redirect!

      assert_select "#first-news[role=status]", expected
      assert_equal 1, heard.count(expected), "It is announced once: #{heard}"
      assert_not_includes response.body, words
      assert_select "[id^=flash-]", false
    end

    def seen = Nokogiri::HTML5(response.body).at_css("main").tap { it.css(".visually-hidden").remove }.text.squish
    def heard = css_select("main [role=status]").map { it.text.squish }
end
