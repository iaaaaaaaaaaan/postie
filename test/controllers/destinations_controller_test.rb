require "test_helper"

class DestinationsControllerTest < ActionDispatch::IntegrationTest
  URL = "https://hooks.slack.com/services/T000/B000/secret"

  setup do
    sign_in_as users(:one)
    @destination = destinations(:deploys)
  end

  test "index links to every destination, by name" do
    alerts = Destination::Slack.create!(name: "alerts", webhook_url: URL)

    get destinations_path

    assert_equal [ [ "alerts", edit_destination_path(alerts) ], [ "deploys", edit_destination_path(@destination) ] ],
      css_select(".list a").map { |link| [ link.text, link["href"] ] }
    assert_select ".empty-state", false
    assert_select "nav [aria-current=page]", /Destinations/
  end

  test "index without destinations says what a destination is" do
    Destination.delete_all

    get destinations_path

    assert_select ".empty-state", /No destinations yet.*receives messages/m
    assert_select "a[href=?]", new_destination_path
  end

  test "create adds a destination" do
    get new_destination_path
    assert_response :success

    assert_difference -> { Destination::Slack.count } => 1 do
      post destinations_path, params: { destination: { name: "alerts", webhook_url: URL } }
    end

    assert_redirected_to destinations_path
    assert_equal "Created alerts.", flash[:notice]
    assert_equal URL, Destination.find_by!(name: "alerts").webhook_url
  end

  test "create without a name and with the URL of another site" do
    assert_no_difference -> { Destination.count } do
      post destinations_path, params: { destination: { name: " ", webhook_url: "https://example.com/" } }
    end

    assert_response :unprocessable_content
    assert_select "#destination_name_error", "Name can't be blank"
    assert_select "#destination_webhook_url_error", "Webhook URL must start with https://hooks.slack.com/"
    assert_select "label", "Webhook URL"
  end

  test "edit shows the name and the URL" do
    get edit_destination_path(@destination)

    assert_select "#destination_name[value=deploys]"
    assert_select "#destination_webhook_url[value=?]", @destination.webhook_url
  end

  test "update changes a destination" do
    patch destination_path(@destination), params: { destination: { name: "releases", webhook_url: URL } }

    assert_redirected_to destinations_path
    assert_equal "Updated releases.", flash[:notice]
    assert_equal [ "releases", URL ], Destination.find(@destination.id).then { [ it.name, it.webhook_url ] }
  end

  test "update without a name" do
    patch destination_path(@destination), params: { destination: { name: "", webhook_url: URL } }

    assert_response :unprocessable_content
    assert_select "#destination_name_error", "Name can't be blank"
    assert_select "dialog", /Delete deploys\?/
    assert_not_equal URL, Destination.find(@destination.id).webhook_url
  end

  test "destroy deletes one destination" do
    alerts = Destination::Slack.create!(name: "alerts", webhook_url: URL)

    delete destination_path(@destination)

    assert_redirected_to destinations_path
    assert_equal "Deleted deploys.", flash[:notice]
    assert_equal [ alerts ], Destination.all
  end
end
