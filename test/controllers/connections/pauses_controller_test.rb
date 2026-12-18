require "test_helper"

class Connections::PausesControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:one)
    @connection = Connection.create!(source: sources(:github), destination: destinations(:deploys), transform: sending("Hello"))
  end

  test "create pauses the connection" do
    post connection_pause_path(@connection)

    assert_redirected_to connections_path
    assert_match "Paused github to deploys.", flash[:notice]
    assert @connection.reload.paused?
  end

  test "destroy resumes the connection and says what goes out" do
    { 0 => "Resumed github to deploys.", 1 => "Resumed github to deploys. 1 held delivery goes out now, oldest first.", 2 => "Resumed github to deploys. 2 held deliveries go out now, oldest first." }.each do |held, notice|
      @connection.pause
      held.times { sources(:github).events.create!(headers: {}, body: "{}") }

      delete connection_pause_path(@connection)

      assert_redirected_to connections_path
      assert_equal notice, flash[:notice]
      assert_not @connection.reload.paused?
      Delivery.destroy_all
    end
  end

  test "a click on the page of a connection leads back there" do
    post connection_pause_path(@connection), headers: { "referer" => "http://www.example.com#{edit_connection_path(@connection)}" }

    assert_redirected_to edit_connection_path(@connection)
  end
end
