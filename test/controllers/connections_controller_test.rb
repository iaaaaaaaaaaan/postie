require "test_helper"
require "test_helpers/delivery_test_helper"
require "test_helpers/draft_test_helper"

class ConnectionsControllerTest < ActionDispatch::IntegrationTest
  include DeliveryTestHelper
  include DraftTestHelper

  setup do
    sign_in_as users(:one)
    @source, @destination = sources(:github), destinations(:deploys)
    @connection = Connection.create!(source: @source, destination: @destination, transform: sending("Hello"))
  end

  test "index links to every connection, by name" do
    alerts = Destination::Slack.create!(name: "alerts", webhook_url: "http://127.0.0.1:9/alerts")
    shop = Connection.create!(source: sources(:shop), destination: alerts, transform: sending("Hello"))
    github = Connection.create!(source: @source, destination: alerts, transform: sending("Hello"))

    get connections_path

    assert_equal [ [ "github to alerts", edit_connection_path(github) ], [ "github to deploys", edit_connection_path(@connection) ], [ "shop to alerts", edit_connection_path(shop) ] ],
      css_select(".list-title a").map { |link| [ link.text, link["href"] ] }
    assert_select ".empty-state", false
    assert_select "nav [aria-current=page]", /Connections/
  end

  {
    "paused" => [ -> { pause }, 0, "Paused", "New events wait here until you resume, each for up to 30 days.", "Resume" ],
    "paused with deliveries" => [ -> { pause }, 3, "Paused · 3 held", "3 deliveries wait here, and new events join them, each for up to 30 days.", "Resume and send 3" ],
    "down" => [ -> { destination.update!(health: "down", failing_since: Time.utc(2026, 12, 19, 9), last_answer: "503 Service Unavailable") }, 36, "Retrying · 36 held",
      "deploys down since 09:00 UTC. Trying the oldest every 5 minutes. Last answer 503 Service Unavailable.", "Pause" ],
    "down since the day before" => [ -> { destination.update!(health: "down", failing_since: Time.utc(2026, 12, 18, 21), last_answer: "Slack did not answer in time.") }, 0, "Retrying",
      "deploys down since 18 Dec 21:00 UTC. The next event tries it. Slack did not answer in time.", "Pause" ],
    "throttled" => [ -> { destination.update!(health: "throttled", next_turn_at: 2.minutes.from_now) }, 2, "Waiting · 2 held", "deploys asked postie to wait. 2 waiting, sending again in 2 minutes.", "Pause" ],
    "catching up" => [ -> { destination.update!(health: "catching_up", next_turn_at: Time.current) }, 2, "Catching up · 2 held", "deploys answers again. Sending the 2 held, oldest first, up to 1 a second.", "Pause" ],
    "in line" => [ -> { destination.update!(next_turn_at: Time.current) }, 12, "Waiting · 12 held", "12 waiting, sending up to 1 a second.", "Pause" ],
    "waiting for another try" => [ -> { tried(1) && destination.update!(failing_since: Time.current, last_answer: "500 Internal Server Error") }, 1, "Retrying · 1 held",
      "1 waiting for another try. Last answer 500 Internal Server Error.", "Pause" ],
    "waiting for another try, next to events on their way" => [ -> { tried(2) }, 3, "Retrying · 3 held", "2 waiting for another try.", "Pause" ],
    "in line with one that waits for another try" => [ -> { tried(1) && destination.update!(next_turn_at: Time.current) }, 12, "Retrying · 12 held", "12 waiting, sending up to 1 a second.", "Pause" ]
  }.each do |state, (change, held, label, words, button)|
    test "the list and the page of a connection say that it is #{state}, and why" do
      travel_to Time.utc(2026, 12, 19, 14)
      held.times { @source.events.create!(headers: {}, body: "{}") }
      @connection.define_singleton_method(:tried) { |count| deliveries.first(count).each { it.attempts.create!(sent_at: Time.current, duration: 80, request_body: "{}", response_code: 500) } }
      @connection.instance_exec(&change)

      { connections_path => ".list-item", edit_connection_path(@connection) => "turbo-frame" }.each do |path, place|
        get path

        assert_select "#{place} .badge", label
        assert_select "#{place} p", /\A\s*#{Regexp.escape words}/
        assert_select "#{place} button", place == ".list-item" && button == "Pause" ? false : button
      end
    end
  end

  test "the editor does not refresh, so it keeps what a person writes there" do
    get edit_connection_path(@connection)

    assert_select "turbo-cable-stream-source", 0
  end

  test "the page of a connection has its name, and says how it is only when something is wrong" do
    get edit_connection_path(@connection)
    assert_select "title", "github to deploys · Postie"
    assert_select "h1", "github to deploys"
    assert_select ".page-header .badge, .page-header-words", false

    @connection.pause
    get edit_connection_path(@connection)
    assert_select ".page-header .badge", "Paused"
  end

  test "the page of a connection says what Pause does before a person presses it, over a button and in the menu of a phone" do
    hint = "Pause holds new events here until you resume, each for up to 30 days. None is lost before that."
    get edit_connection_path(@connection)
    assert_select "#pause-hint, .menu-hint", text: hint, count: 2
    assert_select "button[aria-describedby=pause-hint]", text: "Pause", count: 2

    @connection.pause
    get edit_connection_path(@connection)
    assert_select "#pause-hint, .menu-hint", false
  end

  test "a phone opens a connection at its message, and a new one at its source" do
    get edit_connection_path(@connection)
    assert_select "[role=tab][aria-selected=true]", text: "Transform", count: 1

    get new_connection_path
    assert_select "[role=tab][aria-selected=true]", text: "Input", count: 1
  end

  test "a connection whose events go out as they come needs no words and no button in the list" do
    2.times { @source.events.create!(headers: {}, body: "{}") }

    get connections_path

    assert_select ".list-item .badge, .list-item p, .list-item button", false
  end

  test "a connection whose deliveries failed says so in the list and on its page, and leads to the row of its cause" do
    beside = Connection.create!(source: sources(:shop), destination: @destination, transform: sending("Hello"))
    events = 2.times.map { receive_event(@source, { @connection => :failed }) }
    receive_event(@source, { @connection => :delivered })
    row = wire_path(cause_id: Cause.sole, anchor: "cause_#{Cause.sole.id}")

    { connections_path => "#row_connection_#{@connection.id}", edit_connection_path(@connection) => "turbo-frame" }.each do |path, place|
      get path

      assert_select "#{place} .badge.tone-danger", "Failing · 2 failed"
      assert_select "#{place} p", /\A\s*deploys does not take what postie sends\./
      assert_select "#{place} p a[data-turbo-frame=_top][href=?]", row, "deploys does not take what postie sends"
    end

    get connections_path
    assert_select "#row_connection_#{beside.id} .badge", false, "nothing of this one failed, though its destination is the same"

    get row
    assert_select "#cause_#{Cause.sole.id} button", "Send all 2 again"
    assert_equal events.reverse.map { event_path(it) }, css_select(".line-link").pluck("href")

    post cause_dismissal_path(Cause.sole), params: { failed_until: Time.current.iso8601(6) }
    get connections_path
    assert_select ".list-item .badge, .list-item p", false
  end

  {
    "waits for a person who paused it" => [ -> { pause }, "deploys does not take what postie sends. Paused: 1 delivery waits here, and new events join it, each for up to 30 days." ],
    "waits for a destination that is down" => [ -> { destination.update!(health: "down", failing_since: Time.utc(2026, 12, 19, 9)) },
      "deploys does not take what postie sends. Retrying: deploys down since 09:00 UTC. Holding 1. Trying the oldest every 5 minutes." ],
    "waits for another try" => [ -> { }, "deploys does not take what postie sends. Retrying: 1 waiting for another try." ],
    "failed for another cause" => [ -> { deliveries.pending.sole.tap { it.update!(status: "failed", cause: Cause.behind(:message, self)) } },
      "deploys does not take what postie sends. github to deploys cannot send some events." ]
  }.each do |state, (change, words)|
    test "a connection says that a delivery failed first, and then that another #{state}" do
      travel_to Time.utc(2026, 12, 19, 14)
      %i[ failed retrying ].each { |outcome| receive_event(@source, { @connection => outcome }) }
      @connection.instance_exec(&change)

      { connections_path => ".list-item", edit_connection_path(@connection) => "turbo-frame" }.each do |path, place|
        get path
        assert_select "#{place} .badge", "Failing · #{@connection.deliveries.failed.count} failed"
        assert_select "#{place} p", /\A\s*#{Regexp.escape words}/
      end
    end
  end

  test "a connection to a destination that is still down says so after a person let go of what failed, and so does the navigation" do
    receive_event(@source, { @connection => :failed })
    @destination.update!(health: "down", failing_since: 4.days.ago)
    Delivery.failed.dismiss(by: users(:one))

    get connections_path
    assert_select ".list-item .badge", "Retrying"
    assert_select ".shell-alarm", /1\s+down/

    @connection.pause
    get connections_path
    assert_select ".list-item .badge", "Paused"
    assert_select ".shell-place", /1 of 1 paused/
  end

  test "a connection whose message misses a field says so in the list, and in the navigation" do
    lose(@connection, "body.sender.login")
    lose(@connection, "body.number", closed_at: Time.current)

    get connections_path
    assert_select ".list-item .badge.tone-warning", "1 field gone"
    assert_select ".list-item p", "A field is missing from the events of github."
    assert_select ".list-item p a[data-turbo-frame=_top][href=?]", edit_connection_path(@connection)
    assert_select ".shell-alarm", /1\s+field gone/

    @connection.pause
    get connections_path
    assert_select ".list-item .badge", "Paused"
    assert_select ".list-item p", /each for up to 30 days\. A field is missing from the events of github\./

    @connection.resume
    LostField.close @connection.lost_fields
    get connections_path
    assert_select ".list-item .badge, .list-item p", false
  end

  test "the rows and the navigation tell of the same moment, also when a delivery fails while the page is made" do
    late = ->(*, payload) { receive_event(@source, { @connection => :failed }) if payload[:identifier].end_with?("ui/_list_item.html.erb") }

    ActiveSupport::Notifications.subscribed(late, "render_partial.action_view") { get connections_path }
    assert_equal 1, Delivery.failed.count
    assert_select ".list-item .badge, .shell-alarm", false

    get connections_path
    assert_select ".list-item .badge", "Failing · 1 failed"
    assert_select ".shell-alarm", /1\s+failed/
  end

  test "the list reads what failed, and which fields are gone, at once for all connections" do
    one, five = [ 1, 4 ].map do |count|
      Array.new(count) { |number| connect(@source, "channel #{number}") }.each do |connection|
        receive_event(@source, { connection => :failed })
        lose(connection, "body.number")
      end
      get connections_path

      queries_of { get connections_path }
    end

    assert_select ".list-item .badge", text: "Failing · 1 failed", count: 5
    assert_select ".list-item p a[href*=cause_id]", count: 5
    assert_equal one, five
  end

  test "without a connection, the list and the form say what is there, and lead to the one thing that is missing" do
    Connection.delete_all
    { [ true, true ] => [ "You have both.", "New connection", new_connection_path ],
      [ true, false ] => [ "You have a source.", "New destination", new_destination_path ],
      [ false, true ] => [ "You have a destination.", "New source", new_source_path ],
      [ false, false ] => [ "First comes a source", "New source", new_source_path ] }.each do |(source, destination), (says, label, path)|
      with_only(source:, destination:) do
        [ connections_path, *(new_connection_path unless source && destination) ].each do |page|
          get page

          assert_select "h1", "Connect a source to a destination"
          assert_select ".empty-state-body", /\A#{says}/
          assert_equal [ [ label, path ] ], css_select("main .button").map { [ it.text, it["href"] ] }
        end
      end
    end
  end

  test "a deleted source or destination is nothing to connect" do
    Connection.find_each(&:destroy!)
    @destination.delete_later
    get connections_path

    assert_select "main .button", "New destination"
    assert_select ".empty-state a[href=?]", changes_path(at: "connection"), "Changes"

    Source.find_each(&:delete_later)
    get connections_path
    assert_select "main .button", "New source"
  end

  test "new offers every source and destination, and a first message that works" do
    get new_connection_path

    assert_equal [ [ "github", @source.id.to_s ], [ "shop", sources(:shop).id.to_s ] ], options_of("#draft_source_id")
    assert_equal [ [ "deploys", @destination.id.to_s ] ], options_of("#draft_destination_id")
    assert_select ".output-message-body", "octocat pushed to main · the whole organization"
  end

  test "new has the first message for what sent the newest event of the source that it shows" do
    shop = sources(:shop)
    push = Webhook.new(headers: { "x-github-event" => "push" }, body: { sender: { login: "octocat" }, repository: { full_name: "octocat/hello-world" } }.to_json)
    notification = Webhook.new(headers: { "x-amz-sns-message-type" => "Notification" }, body: { Subject: "Deploy finished", Message: "api is live" }.to_json)

    { push => "octocat pushed · octocat/hello-world", notification => "Deploy finished: api is live · shop" }.each do |webhook, message|
      event = shop.receive(webhook)
      get new_connection_path(source_id: shop)

      assert_select ".output-message-body", message
      assert_select ".output-message-body a[href=?]", event.url
    end
  end

  test "new has a first message for an alarm of CloudWatch, and the fields and the kinds of alarms to build on" do
    shop = sources(:shop)
    alarm = shop.sample(Source::Kind.find("sns"))
    recovered = alarm.body.sub('NewStateValue\\":\\"ALARM', 'NewStateValue\\":\\"OK')
    [ recovered, alarm.body ].each { |body| shop.receive Webhook.new(headers: alarm.headers, body:) }

    get new_connection_path(source_id: shop)

    assert_select ".output-message-body", /\AALARM: checkout-5xx in US West \(Oregon\)\s+Threshold Crossed: .*\s+Since .* · shop\z/m
    assert_select ".output-message-body a[href^='https://us-west-2.console.aws.amazon.com/cloudwatch/']"
    assert_equal [ "CloudWatch · ALARM", "CloudWatch · OK" ], css_select("strong.editor-event-name").map(&:text)
    assert_select "details[open] > summary[data-path='body.Message']"
    assert_select "[data-path='body.Message.AlarmDescription']", /Customers get errors from the checkout API\./
  end

  test "new offers nothing that is deleted, because a connection to it would be refused" do
    sources(:shop).delete_later
    Destination::Slack.create!(name: "alerts", webhook_url: "http://127.0.0.1:9/b").delete_later
    get new_connection_path

    assert_equal [ [ "github", @source.id.to_s ] ], options_of("#draft_source_id")
    assert_equal [ [ "deploys", @destination.id.to_s ] ], options_of("#draft_destination_id")
  end

  test "new starts from a source that stays, not from one that is deleted" do
    @source.delete_later

    [ new_connection_path, new_connection_path(source_id: @source) ].each do |address|
      get address
      assert_select "#draft_source_id option[selected]", "shop", address
    end
  end

  test "create adds a connection" do
    assert_difference -> { Connection.count } => 1 do
      create_connection source: sources(:shop), destination: @destination, transform: sending("Paid")
    end

    assert_redirected_to wire_path, "a first connection leads to the wire, which waits for its message"
    assert_equal "Created shop to deploys.", flash[:notice]
    connection = sources(:shop).connections.sole
    assert_equal [ @destination, sending("Paid") ], [ connection.destination, connection.transform ]
  end

  test "a second press leads on as the first one did, and makes and logs nothing" do
    create = -> { create_connection source: sources(:shop), destination: @destination, transform: sending("Paid") }
    create.call

    assert_no_difference [ -> { Connection.count }, -> { Change.count } ] do
      create.call
    end
    assert_redirected_to wire_path
    assert_equal "Created shop to deploys.", flash[:notice]
  end

  test "create leads to the other connections once postie has sent a message" do
    receive_event(@source, { @connection => :delivered })

    create_connection source: sources(:shop), destination: @destination, transform: sending("Paid")

    assert_redirected_to connections_path
  end

  test "update leads to the wire while it waits for a first event or a first message, also for one that did not arrive" do
    [ -> { Event.destroy_all }, -> { receive_event(@source) }, -> { receive_event(@source, { @connection => :failed }) } ].each do |wait|
      wait.call
      save_connection @connection, transform: sending("Paid")

      assert_redirected_to wire_path
    end
  end

  test "new starts with the ends that a link names" do
    Destination::Slack.create!(name: "alerts", webhook_url: "http://127.0.0.1:9/alerts")

    get new_connection_path(source_id: sources(:shop), destination_id: @destination)
    assert_equal [ "shop", "deploys" ], css_select("[name^='draft['][name$='_id]'] option[selected]").map(&:text)

    get new_connection_path(source_id: "gone", destination_id: "gone")
    assert_equal [ "github", "alerts" ], css_select("[name^='draft['][name$='_id]'] option[selected]").map(&:text)
  end

  test "new says that the two are connected already, and leads to the connections that join them" do
    said = -> do
      get new_connection_path
      css_select("main .alert").filter_map { |alert| [ alert.at_css(".alert-title").text, alert.at_css("a")["href"] ] if alert.at_css("a") }
    end

    assert_equal [ [ "github is already connected to deploys.", edit_connection_path(@connection) ] ], said.call

    other = Connection.create!(source: @source, destination: @destination, transform: sending("Paid"))
    assert_equal [ [ "github is already connected to deploys.", connections_path ] ], said.call

    [ @connection, other ].each(&:delete_later)
    assert_empty said.call
  end

  test "new starts with the source that sent last" do
    receive_event(sources(:shop))

    get new_connection_path

    assert_select "#draft_source_id option[selected]", "shop"
  end

  test "new says what to do with the first message, and then no more" do
    get new_connection_path
    assert_select ".editor-lead", 0

    Connection.delete_all
    get new_connection_path
    assert_select ".editor-lead", /click Send test to see it arrive, and then Create connection/
  end

  # A "<" takes the most room there, and 4 bytes are the longest character.
  test "what a page says about the longest names fits in a cookie" do
    %w[ < 𝄞 ].each do |character|
      [ @source, @destination ].each { it.update!(name: character * Nameable::LONGEST_NAME) }
      save_connection @connection

      assert_redirected_to wire_path
      follow_redirect!
      assert_select "[role=status]", /Updated #{character}{150} to #{character}{150}\./
    end
  end

  test "a flow that cannot run is not saved, and stays in the draft" do
    wrong = sending("Paid").tap { |transform| transform["steps"] *= 2 }

    assert_no_difference -> { Connection.count } do
      create_connection source: sources(:shop), destination: @destination, transform: wrong
    end

    assert_response :unprocessable_content
    assert_select "#draft-state", /postie cannot save this flow\. Transform is invalid\. A Send ends the run, so no step can follow it\./
    assert_equal wrong, Draft.sole.transform
  end

  # Any other in its place would be one that nobody chose, and the next press would save it.
  test "a source or a destination that went while a person chose it leaves its list without a choice, and says what became of it" do
    source = Source.create!(name: "orders", kind: "generic")
    destination = Destination::Slack.create!(name: "alerts", webhook_url: "http://127.0.0.1:9/b")

    [ source, destination ].each(&:delete_later)
    assert_refused "source", source.id, "orders was deleted. Choose another source."
    assert_refused "destination", destination.id, "alerts was deleted. Choose another destination."
    assert_refused "destination", "", "Choose a destination."
  end

  test "update changes a connection, and ends the draft" do
    receive_event(@source, { @connection => :delivered })

    save_connection @connection, source: sources(:shop), transform: sending("Paid")

    assert_redirected_to connections_path
    assert_equal "Updated shop to deploys.", flash[:notice]
    assert_equal [ sources(:shop), sending("Paid") ], @connection.reload.then { |saved| [ saved.source, saved.transform ] }
    assert_empty Draft.all
  end

  test "Save asks before it covers what somebody else saved meanwhile" do
    draft = draft_with(Draft.of_connection(@connection.reload, users(:one)), transform: sending("Mine"))
    page = { draft: fields_of(draft) }
    Current.set(session: users(:two).sessions.create!) { @connection.update!(transform: sending("Theirs")) }

    patch connection_path(@connection), params: page
    assert_select "dialog", /Save over what two@example\.com saved\?/
    assert_equal sending("Theirs"), @connection.reload.transform

    button = css_select("dialog [name='draft[began_from]']").sole
    patch connection_path(@connection), params: page.deep_merge(draft: { began_from: button["value"] })
    assert_redirected_to wire_path
    assert_equal sending("Mine"), @connection.reload.transform
  end

  test "Save asks before it stops every message, and not when none goes now" do
    silent = { "steps" => [] }

    save_connection @connection, transform: silent
    assert_select "#save-connection", /Save a change that stops every message\?.*Now push goes to deploys\./m
    assert_equal sending("Hello"), @connection.reload.transform

    patch css_select("#save-connection [formaction]").sole["formaction"], params: { draft: fields_of(Draft.sole) }
    assert_equal silent, @connection.reload.transform

    save_connection @connection, transform: { "steps" => [ { "id" => "f1", "type" => "filter", "match" => "all", "rules" => [] } ] }
    assert_redirected_to wire_path
  end

  test "destroy deletes one connection, and neither of its ends" do
    other = Connection.create!(source: @source, destination: @destination, transform: sending("Hello"))

    delete connection_path(@connection)

    assert_redirected_to connections_path
    assert_equal "Deleted github to deploys.", flash[:notice]
    assert_equal [ other ], Connection.staying

    travel 31.seconds
    Deletable.finish_deletions
    assert_equal [ [ other ], 2, 1 ], [ Connection.all, Source.count, Destination.count ]
  end

  private
    def with_only(source:, destination:)
      ActiveRecord::Base.transaction(requires_new: true) do
        Source.delete_all unless source
        Destination.delete_all unless destination
        yield
        raise ActiveRecord::Rollback
      end
    end

    def assert_refused(name, id, words)
      Draft.delete_all
      page = { source_id: @source.id, destination_id: @destination.id, sender: "github", began_from: @connection.reload.setup_digest, "#{name}_id": id }

      { post: connections_path, patch: connection_path(@connection) }.each do |method, path|
        public_send method, path, params: { draft: page }

        assert_response :unprocessable_content
        assert_equal [ "Choose a #{name}", "" ], options_of("#draft_#{name}_id").first
        assert_select "#draft_#{name}_id option[selected]", false
        assert_select "#draft_#{name}_id_error", words
        assert_select "#draft-state", /#{Regexp.escape words}/
      end
    end

    def options_of(select)
      css_select("#{select} option").map { |option| [ option.text, option["value"] ] }
    end
end
