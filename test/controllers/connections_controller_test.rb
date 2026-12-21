require "test_helper"
require "test_helpers/delivery_test_helper"

class ConnectionsControllerTest < ActionDispatch::IntegrationTest
  include DeliveryTestHelper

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
      css_select(".list-title").map { |link| [ link.text, link["href"] ] }
    assert_select ".empty-state", false
    assert_select "nav [aria-current=page]", /Connections/
  end

  test "index without connections says what a connection is for" do
    Connection.delete_all

    get connections_path

    assert_select ".empty-state", /No connections yet.*to a destination/m
    assert_select ".empty-state a[href=?]", root_path, "See what comes first"
    assert_select "a[href=?]", new_connection_path
  end

  test "new offers every source and destination, and a flow that works" do
    get new_connection_path

    assert_equal [ [ "github", @source.id.to_s ], [ "shop", sources(:shop).id.to_s ] ], options_of("#connection_source_id")
    assert_equal [ [ "deploys", @destination.id.to_s ] ], options_of("#connection_destination_id")
    assert_equal Transform.starter("slack"), transform_in_form
  end

  test "new offers nothing that is about to be deleted, because a connection to it would be refused" do
    sources(:shop).delete_later
    Destination::Slack.create!(name: "alerts", webhook_url: "http://127.0.0.1:9/b").delete_later
    get new_connection_path

    assert_equal [ [ "github", @source.id.to_s ] ], options_of("#connection_source_id")
    assert_equal [ [ "deploys", @destination.id.to_s ] ], options_of("#connection_destination_id")
  end

  test "a link to a new connection with what is about to go says why it is not there" do
    sources(:shop).delete_later
    get new_connection_path(source_id: sources(:shop).id, destination_id: @destination.id)

    assert_select ".alert", /shop is about to be deleted, so nothing new connects to it\./
    assert_equal [ [ "github", @source.id.to_s ] ], options_of("#connection_source_id")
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

    assert_redirected_to root_path, "a first connection leads to the wire, which waits for its message"
    assert_equal "Created shop to deploys.", flash[:notice]
    connection = sources(:shop).connections.sole
    assert_equal [ @destination, sending("Paid") ], [ connection.destination, connection.transform ]
  end

  test "create leads back to the wire that waits for a first event" do
    Event.delete_all

    post connections_path, params: { connection: { source_id: sources(:shop).id, destination_id: @destination.id, transform: sending("Paid").to_json } }

    assert_redirected_to root_path
  end

  test "create leads to the other connections once postie has sent a message" do
    receive_event(@source, { @connection => :delivered })

    post connections_path, params: { connection: { source_id: sources(:shop).id, destination_id: @destination.id, transform: sending("Paid").to_json } }

    assert_redirected_to connections_path
  end

  test "update leads to the wire while it waits for a first message that did not arrive" do
    receive_event(@source, { @connection => :failed })

    patch connection_path(@connection), params: { connection: { source_id: @source.id, destination_id: @destination.id, transform: sending("Paid").to_json } }

    assert_redirected_to root_path
  end

  test "new starts with the ends that a link names" do
    Destination::Slack.create!(name: "alerts", webhook_url: "http://127.0.0.1:9/alerts")

    get new_connection_path(source_id: sources(:shop), destination_id: @destination)
    assert_equal [ "shop", "deploys" ], css_select("option[selected]").map(&:text).first(2)

    get new_connection_path(source_id: "gone", destination_id: "gone")
    assert_equal [ "alerts" ], css_select("option[selected]").map(&:text).first(1)
  end

  test "new starts with the source that sent last" do
    receive_event(sources(:shop))

    get new_connection_path

    assert_select "#connection_source_id option[selected]", "shop"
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
      patch connection_path(@connection), params: { connection: { transform: sending("Hello").to_json } }

      assert_redirected_to connections_path
      follow_redirect!
      assert_select "[role=status]", /Updated #{character}{150} to #{character}{150}\./
    end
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

  test "update with a destination that another user deleted" do
    patch connection_path(@connection), params: { connection: { source_id: @source.id, destination_id: 0, transform: sending("Hello").to_json } }

    assert_response :unprocessable_content
    assert_select "#connection_destination_id_error", "Destination must exist"
  end

  test "destroy deletes one connection, and neither of its ends" do
    other = Connection.create!(source: @source, destination: @destination, transform: sending("Hello"))

    delete connection_path(@connection)

    assert_redirected_to connections_path
    assert_equal "Deleting github to deploys. Undo takes that back.", flash[:notice]
    assert_equal 2, Connection.count

    travel 31.seconds
    perform_enqueued_jobs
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
