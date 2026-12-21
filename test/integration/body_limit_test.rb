require "test_helper"

# What a stranger can make postie read.
class BodyLimitTest < ActionDispatch::IntegrationTest
  JSON_TYPE = "application/json"
  FORM = "application/x-www-form-urlencoded"
  LIMIT = 512.kilobytes

  [
    [ :get, "/up" ], [ :get, "/session/new" ], [ :post, "/session?email_address=one@example.com&password=wrong" ], [ :post, "/passwords?email_address=one@example.com" ],
    [ :patch, "/passwords/a-token" ], [ :get, "/auth/oidc/callback" ], [ :post, "/sources" ], [ :post, "/nowhere" ], [ :post, "/scim/v2/Users" ], [ :post, "/scim/v2/nowhere" ]
  ].each do |verb, path|
    test "nobody reads the JSON that a stranger sends with #{verb.upcase} #{path.split("?").first}, and it has a limit" do
      [ JSON_TYPE, "application/scim+json" ].each do |type|
        log = capture_log { send_body '{"a":"a private note"}', type, verb, path }

        assert_includes 200..404, response.status
        assert_not request.has_header?("RAW_POST_DATA"), type
        assert_no_match "a private note", log
      end

      send_body " " * (LIMIT + 1), JSON_TYPE, verb, path
      assert_response :content_too_large
    end
  end

  test "a form of 512 KB is read, and a larger one is not" do
    send_body "note=#{"a" * (LIMIT - 5)}"
    assert_redirected_to new_session_path
    assert_equal LIMIT - 5, request.request_parameters["note"].size

    log = capture_log { send_body "note=#{"a" * (LIMIT - 4)}" }
    assert_response :content_too_large
    assert_equal "This request is larger than 512 KB, which is more than postie reads.\n", response.body
    assert_empty log
  end

  test "a name with many brackets is refused" do
    send_body "a#{"[b]" * 7}=1"
    assert_redirected_to new_session_path

    send_body "a#{"[b]" * 8}=1"
    assert_response :bad_request
  end

  {
    "files" => 129.times.map { %(--x\r\ncontent-disposition: form-data; name="a"; filename="a"\r\n\r\n\r\n) }.join + "--x--\r\n",
    "parts" => 4097.times.map { %(--x\r\ncontent-disposition: form-data; name="a"\r\n\r\n\r\n) }.join + "--x--\r\n"
  }.each do |things, body|
    test "a form with more #{things} than Rack reads is refused" do
      send_body body, "multipart/form-data; boundary=x"

      assert_response :bad_request
      assert_equal "postie cannot read the form in this request.\n", response.body
    end
  end

  test "the largest transform fits in a form, however many bytes its characters take" do
    sign_in_as users(:one)
    destination, event = destinations(:deploys), events(:push)
    smallest = sending("").to_json.bytesize
    transform = sending("é" * ((Transform::MAX_SIZE - smallest) / 2)).to_json

    assert_difference -> { Connection.count } do
      post connections_path, params: { connection: { source_id: sources(:shop).id, destination_id: destination.id, transform: } }
    end
    post destination_preview_path(destination), params: { transform:, event_id: event.id, event_ids: [ event.id ] }
    assert_equal "send", response.parsed_body["results"].sole["status"]
  end

  private
    def send_body(body, type = FORM, verb = :post, path = "/sources")
      process verb, path, env: { "rack.input" => StringIO.new(body), "CONTENT_LENGTH" => body.bytesize.to_s, "CONTENT_TYPE" => type }
    end
end
