require "test_helper"
require "test_helpers/delivery_test_helper"

class ResendsControllerTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper
  include DeliveryTestHelper

  setup do
    sign_in_as users(:one)
    Event.delete_all
    @github = sources(:github)
    @deploys, @eng = connect(@github, "#deploys"), connect(@github, "#eng")
  end

  test "a person ticks events on a wire that holds still" do
    events = 2.times.map { receive_event(@github, { @deploys => :failed }) }
    get wire_path
    assert_select "a[href=?]", wire_path(choose: 1), "Send events again…"
    assert_select "input[name='event_ids[]']", false

    get wire_path(choose: 1, source_id: @github.id)
    assert_select "turbo-cable-stream-source", false
    assert_equal events.reverse.map { it.id.to_s }, css_select("form[action='#{new_resend_path}'] input[name='event_ids[]']").map { it["value"] }
    assert_select ".choice-bar a[href=?]", new_resend_path(source_id: @github.id, all: 1, newest: events.last.id), "Take all 2"
    assert_select ".choice-bar a[href=?]", wire_path(source_id: @github.id, anchor: "events"), "Cancel"
    assert_select ".card, .strip", false
  end

  test "older lines come in with what was ticked before" do
    events = 51.times.map { receive_event(@github) }

    get wire_path(choose: 1)
    assert_select "button[formaction='#{wire_path}'][name=limit][value='100']", "Show older events"

    get wire_path(choose: 1, limit: 100, event_ids: [ events.last.id ])
    assert_equal [ events.last.id.to_s ], css_select("input[name='event_ids[]'][checked]").map { it["value"] }

    get wire_path(choose: 1, before: events[10].id, event_ids: [ events.last.id ])
    assert_select "input[type=hidden][name='event_ids[]'][value='#{events.last.id}']"
  end

  test "past the lines that one page holds, the next page begins with an older event" do
    Event.insert_all!(Array.new(201) { { source_id: @github.id, headers: {}, body: "1" } })
    get wire_path(choose: 1, limit: 200)

    second = Event.order(:id).second.id
    assert_select "button[formaction='#{wire_path}'][name=before][value='#{second}']", "Show older events"
  end

  test "the next page says for each connection what did not arrive, what was skipped, what is there already, and what stays" do
    events = [
      receive_event(@github, { @deploys => :failed, @eng => :delivered }), receive_event(@github, { @deploys => :skipped, @eng => :delivered }),
      receive_event(@github, { @deploys => :queued, @eng => :queued }), receive_event(@github)
    ]
    get new_resend_path(event_ids: events)

    assert_equal [
      [ "again[]", true, "1 failed: github to #deploys", "It goes as a new message." ],
      [ "again[]", false, "1 was skipped: github to #deploys", "The connection looks at it again, and can skip it again." ],
      [ "second[]", false, "2 arrived already: github to #eng", "They go a second time, so #eng gets each of them twice." ]
    ], parts
    assert_select "a[href=?]", wire_path(anchor: "events"), "Cancel"
    assert_select "li", "2 deliveries are on the way already."
    assert_select "li", "1 event is at no connection: it is a repeat, came before one was there, or lost the one that was there."
    assert_select ".warning", "#deploys does not take what postie sends. Send again here sends it without a check. The wire sends one first, and the others only once it arrived."
  end

  test "an event does not go again with the others once a person sent a repeat of it, unless somebody ticks it" do
    original = receive_event(@github, { @deploys => :failed }, sender_id: "1")
    receive_event(@github, sender_id: "1").release
    another = receive_event(@github, { @deploys => :failed })
    get new_resend_path(all: 1, source_id: @github)

    assert_equal [
      [ "again[]", true, "1 failed: github to #deploys", "It goes as a new message." ],
      [ "again[]", false, "1 is not needed any more: github to #deploys", "It goes as a new message." ]
    ], parts
    assert_equal [ another, original ].map { it.deliveries.sole.id.to_s }, css_select("input[type=checkbox]").pluck("value")
  end

  test "a message to an endpoint goes again with its ID, which a chat message does not have" do
    endpoint = Connection.create!(source: @github, destination: Destination::Http.create!(name: "Billing API", url: "http://127.0.0.1:9/a"), transform: Transform.starter("http"))
    lost, unneeded, arrived = %i[ failed failed delivered ].map { receive_event(@github, { endpoint => it }) }
    unneeded.deliveries.dismiss(by: users(:one))
    get new_resend_path(event_ids: [ lost, unneeded, arrived ])

    assert_equal [
      [ "again[]", true, "1 failed: github to Billing API", "It goes with the same ID as before." ],
      [ "again[]", false, "1 is not needed any more: github to Billing API", "It goes with the same ID as before." ],
      [ "second[]", false, "1 arrived already: github to Billing API", "It goes a second time with a new ID, so Billing API gets it twice." ]
    ], parts
  end

  test "what went to another place than its connection leads to now says where it went, and that it goes to the new one" do
    events = %i[ failed skipped delivered ].map { receive_event(@github, { @deploys => it }) }
    @deploys.update!(destination: @eng.destination)
    events << receive_event(@github, { @deploys => :delivered })
    receive_event(@github, { @eng => :failed })
    get new_resend_path(event_ids: events)

    assert_equal [
      [ "again[]", true, "1 failed: github to #deploys", "It goes to #eng now, as a new message." ],
      [ "again[]", false, "1 was skipped: github to #deploys", "The connection looks at it again, and can skip it again. What it sends goes to #eng now." ],
      [ "second[]", false, "1 arrived already: github to #deploys", "It goes to #eng now, as a new message." ],
      [ "second[]", false, "1 arrived already: github to #eng", "It goes a second time, so #eng gets it twice." ]
    ], parts
    assert_select ".warning", text: /\A#eng does not take what postie sends\./, count: 4

    @deploys.update!(destination: Destination::Http.create!(name: "Billing API", url: "http://127.0.0.1:9/a"), transform: Transform.starter("http"))
    get new_resend_path(event_ids: events)
    assert_equal [ "It goes to Billing API now, with the same ID as before.", "It goes to Billing API now, with a new ID." ], parts.map(&:last).values_at(0, 2)
  end

  test "what may have arrived, because no answer came to it, has a warning" do
    lost = receive_event(@github, { @deploys => :failed })
    lost.deliveries.sole.attempts.sole.update!(no_answer)
    get new_resend_path(event_ids: [ lost ])
    assert_select ".warning", "The message may have arrived in a try that got no answer. If it is sent again, Slack may show it twice."

    get new_resend_path(event_ids: [ lost, receive_event(@github, { @deploys => :failed }) ])
    assert_select ".warning", "Some messages may have arrived in tries that got no answer. If they are sent again, Slack may show them twice."

    lost.deliveries.sole.update!(status: :delivered)
    get new_resend_path(event_ids: [ lost ])
    assert_select ".list-item p", "It goes a second time, so #deploys gets it twice."
    assert_select ".warning", { text: /may have arrived/, count: 0 }, "it is there"
  end

  test "what a paused connection gets waits there, and the page says until when" do
    @deploys.pause
    events = 2.times.map { receive_event(@github, { @deploys => :skipped }) }

    { events.first(1) => "it waits until someone resumes it, or until the event is 30 days old.",
      events => "they wait until someone resumes it, or until the events are 30 days old." }.each do |chosen, words|
      get new_resend_path(event_ids: chosen)
      assert_select ".warning", "github to #deploys is paused, so #{words}"
    end
  end

  test "what goes to a destination that is down waits there, and the page says so" do
    travel_to Time.utc(2026, 12, 19, 14, 0)
    @deploys.destination.update!(health: "down", failing_since: 1.hour.ago)
    events = 2.times.map { receive_event(@github, { @deploys => :skipped }) }

    { events.first(1) => "it waits", events => "they wait" }.each do |chosen, words|
      get new_resend_path(event_ids: chosen)
      assert_select ".warning", "#deploys has been down since 13:00 UTC, so #{words} until it answers."
    end
  end

  test "a smaller event of the same connections goes again without a word about the size of another one" do
    stub_const(Transform, :LARGEST_EVENT, 1.kilobyte) do
      perform_enqueued_jobs { @github.events.create!(headers: {}, body: %({"note":"#{"x" * 2.kilobytes}"})) }
    end
    get new_resend_path(event_ids: [ receive_event(@github, { @deploys => :failed, @eng => :delivered }) ])

    assert_equal [ "#deploys does not take what postie sends. Send again here sends it without a check. The wire sends one first, and the others only once it arrived." ],
      css_select(".warning").map { it.text.squish }
  end

  test "events of one connection that failed for two causes get a word for each" do
    large = stub_const(Transform, :LARGEST_EVENT, 1.kilobyte) do
      perform_enqueued_jobs { @github.events.create!(headers: {}, body: %({"note":"#{"x" * 2.kilobytes}"})) }
    end
    get new_resend_path(event_ids: [ large, receive_event(@github, { @deploys => :failed }) ])

    assert_equal [
      [ "github to #deploys cannot send events this large. Another try gets the same result.",
        "#deploys does not take what postie sends. Send again here sends them without a check. The wire sends one first, and the others only once it arrived." ],
      [ "github to #eng cannot send events this large. Another try gets the same result." ]
    ], css_select(".list-item").map { |part| part.css(".warning").map { it.text.squish } }
  end

  test "what arrived at a single connection is ticked, since that is all there is to send" do
    event = receive_event(@github, { @eng => :delivered })
    get new_resend_path(event_id: event)

    assert_select "h1", "Send event #{event.id} again"
    assert_equal [ [ "second[]", true ] ], parts.map { it.first(2) }
  end

  test "exactly the ticked ones go, and the line of each destination starts" do
    failed, other = 2.times.map { receive_event(@github, { @deploys => :failed, @eng => :delivered }) }
    get new_resend_path(event_ids: [ failed.id ])
    fields = css_select("input[type=checkbox]").group_by { it["name"] }.transform_values { |boxes| boxes.map { it["value"] } }

    assert_enqueued_jobs 2, only: DeliveryJob do
      post resends_path, params: fields
    end
    assert_redirected_to wire_path
    assert_equal "Sending 2 deliveries again, oldest first.", flash[:notice]
    assert_equal({ "pending" => 1, "delivered" => 1 }, failed.deliveries.where(connection: [ @deploys, @eng ], resend_of_id: nil).group(:status).count)
    assert_equal [ @eng, users(:one) ], failed.deliveries.where.not(resend_of_id: nil).sole.then { [ it.connection, it.resent_by ] }
    assert_equal %w[ delivered failed ], other.deliveries.pluck(:status).sort
  end

  test "an event that arrived while a person chose does not go again, and the notice says so" do
    events = 2.times.map { receive_event(@github, { @deploys => :failed }) }
    get new_resend_path(event_ids: events)
    fields = css_select("input[type=checkbox]").map { it["value"] }
    events.first.deliveries.sole.update!(status: :delivered)

    post resends_path, params: { again: fields }
    assert_equal "Sending 1 delivery again. 1 is not as you saw it any more, so postie left it alone.", flash[:notice]
    assert_equal 0, Delivery.where.not(resend_of_id: nil).count

    post resends_path, params: { again: fields }
    assert_match(/\ANothing went out\./, flash[:alert])
  end

  test "an event that went out twice is there once to choose, as the one that went last" do
    delivery = receive_event(@github, { @eng => :delivered }).deliveries.sole
    post resends_path, params: { second: [ delivery.id ] }
    second = delivery.reload.resend
    second.update!(status: :delivered)

    get new_resend_path(event_ids: [ delivery.event_id ])
    assert_equal second.id.to_s, css_select("input[type=checkbox]").sole["value"]
  end

  test "all that the filters leave goes to the next page, without what came since" do
    mine = receive_event(@github, { @deploys => :failed }, body: { customer: "cus_1" }.to_json)
    receive_event(@github, { @deploys => :failed }, body: { customer: "cus_2" }.to_json)
    newest = Event.maximum(:id)
    receive_event(@github, { @deploys => :failed }, body: { customer: "cus_1" }.to_json)

    get new_resend_path(all: 1, find: "cus_1", newest:)
    assert_equal mine.deliveries.ids.join(" "), css_select("input[type=checkbox]").sole["value"]
  end

  test "nothing to choose, nothing chosen and nothing to send say so" do
    get new_resend_path
    assert_redirected_to wire_path(choose: 1)
    assert_equal "Choose at least one event.", flash[:alert]

    post resends_path
    assert_equal "Choose what to send again.", flash[:alert]

    get new_resend_path(event_ids: [ receive_event(@github, { @eng => :queued }).id ])
    assert_select ".empty-state", /Nothing of this can go again now/
    assert_select "li", "1 delivery is on the way already."
  end

  test "the page of an event sends one delivery, says who asked, and that it went out twice" do
    users(:one).update!(full_name: "Avery Stone")
    travel_to Time.utc(2026, 12, 19, 14, 3)
    event = receive_event(@github, { @deploys => :failed, @eng => :delivered }, at: 1.hour.ago)
    failed, delivered = event.deliveries.order(:id).to_a

    post resends_path, params: { again: [ failed.id ], event_id: event.id }
    assert_redirected_to event_path(event)
    post resends_path, params: { second: [ delivered.id ], event_id: event.id }
    follow_redirect!

    assert_select ".list-item", /#deploys\s+On its way.*Sending…/m
    assert_equal 3, css_select(".list-item").size
    assert_select ".list-item", /Avery Stone \(one@example\.com\) sent the event once more at 14:03 UTC, after it had arrived\./

    get wire_path
    assert_equal [ "#deploys", "#eng" ], css_select(".line-end strong").map(&:text), "a line has each destination once"
    assert_select ".line-note", "Sent again by Avery Stone (one@example.com), now"
  end

  test "the page of an event sends again from a delivery with that one ticked, and nothing else" do
    event = receive_event(@github, { @deploys => :failed, @eng => :delivered })
    get event_path(event)
    get css_select("a[aria-label='Send again to #eng…']").sole["href"]

    assert_equal [ [ "again[]", false ], [ "second[]", true ] ], parts.map { it.first(2) }
  end

  test "a person lets go of one delivery, and can change their mind" do
    event = receive_event(@github, { @deploys => :failed })
    delivery = event.deliveries.sole

    post delivery_dismissal_path(delivery)
    assert_redirected_to event_path(event)
    follow_redirect!
    assert_select ".list-item", /one@example\.com marked it as not needed at /
    assert_select ".list-item form button", { text: "Mark as not needed", count: 0 }
    assert_select ".shell-alarm", false

    post delivery_dismissal_path(delivery)
    assert_match(/no longer counts as failed/, flash[:alert])

    post resends_path, params: { again: [ delivery.id ] }
    assert delivery.reload.pending?
  end

  private
    def parts
      css_select(".list-item").map { |part| [ part.at_css("input")["name"], part.at_css("input")["checked"].present?, *part.css("label, p:not(:has(.warning))").map { it.text.squish } ] }
    end
end
