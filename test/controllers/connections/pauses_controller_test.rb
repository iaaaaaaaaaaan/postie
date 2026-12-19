require "test_helper"

class Connections::PausesControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:one)
    @connection = Connection.create!(source: sources(:github), destination: destinations(:deploys), transform: sending("Hello"))
  end

  test "create pauses the connection" do
    post connection_pause_path(@connection)

    assert_redirected_to connections_path
    assert @connection.reload.paused?
  end

  test "destroy resumes the connection" do
    @connection.pause

    delete connection_pause_path(@connection)

    assert_redirected_to connections_path
    assert_not @connection.reload.paused?
  end

  test "the list says what happens after a click, and not that held deliveries go out while their destination takes none" do
    2.times { sources(:github).events.create!(headers: {}, body: "{}") }

    {
      { health: "up" } => [ "Resume and send 2", "2 waiting, sending up to 1 a second." ],
      { health: "down", failing_since: Time.utc(2026, 12, 19, 9) } => [ "Resume", /down since .* Holding 2\. Trying the oldest every 5 minutes/ ],
      { health: "throttled", next_turn_at: 1.hour.from_now } => [ "Resume", "deploys asked postie to wait. 2 waiting, sending again in about 1 hour." ]
    }.each do |state, (button, words)|
      destinations(:deploys).update_columns(failing_since: nil, next_turn_at: nil, **state)
      post connection_pause_path(@connection)
      follow_redirect!
      assert_select "[role=status]", false, "a notice would move the list"
      assert_select ".list-item button", button

      delete connection_pause_path(@connection)
      follow_redirect!
      assert_select "[role=status]", false
      assert_select ".list-item p", words
    end
  end

  test "a click on the page of a connection leads back there" do
    post connection_pause_path(@connection), headers: { "referer" => "http://www.example.com#{edit_connection_path(@connection)}" }

    assert_redirected_to edit_connection_path(@connection)
  end
end
