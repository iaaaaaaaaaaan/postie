require "test_helper"

class Events::BodiesControllerTest < ActionDispatch::IntegrationTest
  setup { sign_in_as users(:one) }

  test "the payload of an event is a download, byte for byte" do
    assert_download %({ "a":1.0,  "b":"é", "a":2 }\n), type: "application/json", extension: "json", body: %({ "a":1.0,  "b":"é", "a":2 }\n)
  end

  test "a payload that did not come as JSON is a download as it came" do
    assert_download "a=1&b=%C3%A9", type: "text/plain", extension: "txt", body: '{"a":"1","b":"é"}', raw_body: "a=1&b=%C3%A9", read_as: "form"
  end

  private
    def assert_download(content, type:, extension:, **attributes)
      event = sources(:github).events.create!(headers: {}, **attributes)

      get event_body_path(event)

      assert_equal content, response.body.force_encoding(Encoding::UTF_8)
      assert_equal type, response.media_type
      assert_match(/\Aattachment; filename="event-#{event.id}.#{extension}"/, response.headers["Content-Disposition"])
    end
end
