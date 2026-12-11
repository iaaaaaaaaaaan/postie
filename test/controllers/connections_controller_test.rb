require "test_helper"

class ConnectionsControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:one)
    @source, @destination = sources(:github), destinations(:deploys)
    @connection = Connection.create!(source: @source, destination: @destination, template: "Hello")
  end

  test "index links to every connection, by name" do
    alerts = Destination::Slack.create!(name: "alerts", webhook_url: "http://127.0.0.1:9/alerts")
    stripe = Connection.create!(source: sources(:stripe), destination: alerts, template: "Hello")
    github = Connection.create!(source: @source, destination: alerts, template: "Hello")

    get connections_path

    assert_equal [ [ "github to alerts", edit_connection_path(github) ], [ "github to deploys", edit_connection_path(@connection) ], [ "stripe to alerts", edit_connection_path(stripe) ] ],
      css_select(".list a").map { |link| [ link.text, link["href"] ] }
    assert_select ".empty-state", false
    assert_select "nav [aria-current=page]", /Connections/
  end

  test "index without connections says what a connection is for" do
    Connection.delete_all

    get connections_path

    assert_select ".empty-state", /No connections yet.*to a destination/m
    assert_select "a[href=?]", new_connection_path
  end

  test "new offers every source and destination, and a template that works" do
    get new_connection_path

    assert_equal [ [ "github", @source.id.to_s ], [ "stripe", sources(:stripe).id.to_s ] ], options_of("#connection_source_id")
    assert_equal [ [ "deploys", @destination.id.to_s ] ], options_of("#connection_destination_id")
    assert_equal "New event from *{{ source.name }}*: <{{ event.url }}|View>", css_select("#connection_template").text.strip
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
      post connections_path, params: { connection: { source_id: sources(:stripe).id, destination_id: @destination.id, template: "Paid" } }
    end

    assert_redirected_to connections_path
    assert_equal "Created stripe to deploys.", flash[:notice]
    connection = sources(:stripe).connections.sole
    assert_equal [ @destination, "Paid" ], [ connection.destination, connection.template ]
  end

  test "create with a template that has an error" do
    assert_no_difference -> { Connection.count } do
      post connections_path, params: { connection: { source_id: sources(:stripe).id, destination_id: @destination.id, template: "{{" } }
    end

    assert_response :unprocessable_content
    assert_select "#connection_template_error", /Template is invalid\. Liquid syntax error/
    assert_select "#connection_source_id [selected]", "stripe"
    assert_equal "{{", css_select("#connection_template").text.strip
  end

  test "create with a destination that another user deleted" do
    post connections_path, params: { connection: { source_id: @source.id, destination_id: 0, template: "Hello" } }

    assert_response :unprocessable_content
    assert_select "#connection_destination_id_error", "Destination must exist"
  end

  test "update changes a connection" do
    get edit_connection_path(@connection)
    assert_equal "Hello", css_select("#connection_template").text.strip

    patch connection_path(@connection), params: { connection: { source_id: sources(:stripe).id, destination_id: @destination.id, template: "Paid" } }

    assert_redirected_to connections_path
    assert_equal "Updated stripe to deploys.", flash[:notice]
    assert_equal [ sources(:stripe), "Paid" ], @connection.reload.then { [ it.source, it.template ] }
  end

  test "update with a destination that another user deleted" do
    patch connection_path(@connection), params: { connection: { source_id: @source.id, destination_id: 0, template: "Hello" } }

    assert_response :unprocessable_content
    assert_select "#connection_destination_id_error", "Destination must exist"
  end

  test "destroy deletes one connection, and neither of its ends" do
    other = Connection.create!(source: @source, destination: @destination, template: "Hello")

    delete connection_path(@connection)

    assert_redirected_to connections_path
    assert_equal "Deleted github to deploys.", flash[:notice]
    assert_equal [ [ other ], 2, 1 ], [ Connection.all, Source.count, Destination.count ]
  end

  private
    def options_of(select)
      css_select("#{select} option").map { |option| [ option.text, option["value"] ] }
    end
end
