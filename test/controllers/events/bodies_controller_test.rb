require "test_helper"

class Events::BodiesControllerTest < ActionDispatch::IntegrationTest
  test "the payload of an event is a download, byte for byte" do
    body = %({ "a":1.0,  "b":"é", "a":2 }\n)
    event = sources(:github).events.create!(headers: {}, body:)
    sign_in_as users(:one)

    get event_body_path(event)

    assert_equal body, response.body.force_encoding(Encoding::UTF_8)
    assert_equal "application/json", response.media_type
    assert_match(/\Aattachment; filename="event-#{event.id}.json"/, response.headers["Content-Disposition"])
  end
end
