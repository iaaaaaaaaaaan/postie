require "test_helper"
require "test_helpers/agent_test_helper"

class ConnectionsControllerTest < ActionDispatch::IntegrationTest
  include AgentTestHelper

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
      css_select(".list a").map { |link| [ link.text, link["href"] ] }
    assert_select ".empty-state", false
    assert_select "nav [aria-current=page]", /Connections/
  end

  {
    "paused" => [ -> { pause }, 0, "Paused", "New events wait here until you resume.", "Resume" ],
    "paused with deliveries" => [ -> { pause }, 3, "Paused · 3 held", "3 deliveries wait here, and new events join them.", "Resume and send 3" ],
    "down" => [ -> { destination.update!(health: "down", failing_since: Time.utc(2026, 12, 19, 9), last_answer: "503 Service Unavailable") }, 36, "Retrying · 36 held",
      "deploys down since 09:00 UTC. Holding 36. Trying the oldest every 5 minutes. Last answer 503 Service Unavailable.", "Pause" ],
    "down since the day before" => [ -> { destination.update!(health: "down", failing_since: Time.utc(2026, 12, 18, 21), last_answer: "Slack did not answer in time.") }, 0, "Retrying",
      "deploys down since 18 Dec 21:00 UTC. The next event tries it. Last answer Slack did not answer in time.", "Pause" ],
    "throttled" => [ -> { destination.update!(health: "throttled", next_turn_at: 2.minutes.from_now) }, 2, "Waiting · 2 held", "Slack asked postie to wait. 2 waiting, sending again in 2 minutes.", "Pause" ],
    "catching up" => [ -> { destination.update!(health: "catching_up", next_turn_at: Time.current) }, 2, "Catching up · 2 held", "deploys answers again. Sending the 2 held, oldest first, up to 1 a second.", "Pause" ],
    "in line" => [ -> { destination.update!(next_turn_at: Time.current) }, 12, "Waiting · 12 held", "12 waiting, sending up to 1 a second.", "Pause" ],
    "in line for a slow destination" => [ -> { update!(destination: Destination::Telegram.create!(name: "ops", bot_token: "1:#{"a" * 35}", chat_id: "-1")) }, 12, "Waiting · 12 held", "12 waiting, sending up to 20 a minute.", "Pause" ],
    "waiting for another try" => [ -> { destination.update!(failing_since: Time.current, last_answer: "500 Internal Server Error") }, 1, "Waiting · 1 held", "1 waiting for another try. Last answer 500 Internal Server Error.", "Pause" ],
    "gathering a bundle" => [ -> { deliveries.update_all(bundle_at: Time.utc(2026, 12, 19, 14, 3)) }, 35, "Waiting · 35 held", "35 waiting, to go as one message at 14:03 UTC.", "Pause" ]
  }.each do |state, (change, held, label, words, button)|
    test "the list and the page of a connection say that it is #{state}, and why" do
      travel_to Time.utc(2026, 12, 19, 14)
      held.times { @source.events.create!(headers: {}, body: "{}") }
      @connection.instance_exec(&change)

      { connections_path => ".list-item", edit_connection_path(@connection) => "turbo-frame" }.each do |path, place|
        get path

        assert_select "#{place} .badge", label
        assert_select "#{place} p", words
        assert_select "#{place} button", button
      end
    end
  end

  test "nobody connects an AI agent, which asks for a source by itself" do
    agent = create_agent
    get new_connection_path
    assert_select "select[name='connection[destination_id]'] option", text: agent.name, count: 0

    assert_no_difference -> { Connection.count } do
      post connections_path, params: { connection: { source_id: @source.id, destination_id: agent.id, transform: Transform.starter("agent").to_json } }
    end
    assert_response :unprocessable_content
  end

  test "what an agent asked for has a transform of its own, and stays between its source and the agent" do
    connection = subscription_of(create_agent, "https://agent.example.com/hooks").connection
    get edit_connection_path(connection)
    assert_equal [ "github", "Release bot" ], css_select(".editor-header option").map(&:text)

    patch connection_path(connection), params: { connection: { transform: { mode: "javascript", code: "return { data: { ref: body.ref } }" }.to_json } }
    assert_redirected_to connections_path
    assert_equal "javascript", connection.reload.transform["mode"]

    [ { source_id: sources(:shop).id }, { destination_id: @destination.id } ].each do |change|
      patch connection_path(connection), params: { connection: change }
      assert_response :unprocessable_content
    end
    assert_equal [ @source, "agent" ], connection.reload.then { [ it.source, it.destination.kind ] }
  end

  test "a connection whose events go out as they come needs no words in the list" do
    @source.events.create!(headers: {}, body: "{}")

    get connections_path

    assert_select ".list-item .badge, .list-item p", false
    assert_select ".list-item button", "Pause"
  end

  test "index without connections says what a connection is for" do
    Connection.delete_all

    get connections_path

    assert_select ".empty-state", /No connections yet.*to a destination/m
    assert_select "a[href=?]", new_connection_path
  end

  test "new offers every source and destination, and a flow that works" do
    get new_connection_path

    assert_equal [ [ "github", @source.id.to_s ], [ "shop", sources(:shop).id.to_s ] ], options_of("#connection_source_id")
    assert_equal [ [ "deploys", @destination.id.to_s ] ], options_of("#connection_destination_id")
    assert_equal Transform.starter("slack"), transform_in_form
  end

  test "new without a source leads to a new source" do
    Source.destroy_all

    get new_connection_path

    assert_select ".empty-state a[href=?]", new_source_path
    assert_select "form.form-narrow", false
  end

  test "new without a destination leads to a new destination" do
    Destination.destroy_all

    get new_connection_path

    assert_select ".empty-state a[href=?]", new_destination_path
    assert_select "form.form-narrow", false
  end

  test "create adds a connection" do
    assert_difference -> { Connection.count } => 1 do
      post connections_path, params: { connection: { source_id: sources(:shop).id, destination_id: @destination.id, transform: sending("Paid").to_json } }
    end

    assert_redirected_to connections_path
    assert_equal "Created shop to deploys.", flash[:notice]
    connection = sources(:shop).connections.sole
    assert_equal [ @destination, sending("Paid") ], [ connection.destination, connection.transform ]
  end

  test "create with a flow that has an error" do
    transform = sending("Paid").tap { it["steps"] *= 2 }

    assert_no_difference -> { Connection.count } do
      post connections_path, params: { connection: { source_id: sources(:shop).id, destination_id: @destination.id, transform: transform.to_json } }
    end

    assert_response :unprocessable_content
    assert_select "#connection_transform_error", /Transform is invalid\. A Send ends the run, so no step can follow it\./
    assert_select "#connection_source_id [selected]", "shop"
    assert_equal transform, transform_in_form
  end

  test "create with a destination that another user deleted" do
    post connections_path, params: { connection: { source_id: @source.id, destination_id: 0, transform: sending("Hello").to_json } }

    assert_response :unprocessable_content
    assert_select "#connection_destination_id_error", "Destination must exist"
  end

  test "update changes a connection" do
    get edit_connection_path(@connection)
    assert_equal sending("Hello"), transform_in_form

    patch connection_path(@connection), params: { connection: { source_id: sources(:shop).id, destination_id: @destination.id, transform: sending("Paid").to_json } }

    assert_redirected_to connections_path
    assert_equal "Updated shop to deploys.", flash[:notice]
    assert_equal [ sources(:shop), sending("Paid") ], @connection.reload.then { [ it.source, it.transform ] }
  end

  test "update bundles a burst, and stops to" do
    patch connection_path(@connection), params: { connection: { bundle_over: "10", bundle_within: "300" } }
    assert_equal [ 10, 300 ], @connection.reload.values_at(:bundle_over, :bundle_within)

    get edit_connection_path(@connection)
    assert_select "input[role=switch][checked]"
    assert_select "#connection_bundle_over [selected]", "10"
    assert_select "#connection_bundle_within [selected]", "5 minutes"

    patch connection_path(@connection), params: { connection: { bundle_over: "" } }
    assert_nil @connection.reload.bundle_over

    get edit_connection_path(@connection)
    assert_select "input[role=switch][checked]", false
    assert_select "#connection_bundle_over[disabled] [selected]", "5"
  end

  test "update with a destination that another user deleted" do
    patch connection_path(@connection), params: { connection: { source_id: @source.id, destination_id: 0, transform: sending("Hello").to_json } }

    assert_response :unprocessable_content
    assert_select "#connection_destination_id_error", "Destination must exist"
  end

  test "destroy deletes one connection, and neither of its ends" do
    other = Connection.create!(source: @source, destination: @destination, transform: sending("Hello"))

    delete connection_path(@connection)

    assert_redirected_to connections_path
    assert_equal "Deleted github to deploys.", flash[:notice]
    assert_equal [ [ other ], 2, 1 ], [ Connection.all, Source.count, Destination.count ]
  end

  private
    def transform_in_form
      JSON.parse(css_select("#connection_transform").sole["value"])
    end

    def options_of(select)
      css_select("#{select} option").map { |option| [ option.text, option["value"] ] }
    end
end
