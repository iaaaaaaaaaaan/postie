require "test_helper"

class Sources::RefusedRequests::BodiesControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:one)
    @source = sources(:github)
  end

  test "the body of a refused request is a download, byte for byte" do
    body = "\xFF<script>#{"é" * 100.kilobytes}".b
    @source.receive(Webhook.new(body:))
    refused_request = @source.refused_requests.sole
    file = %(attachment; filename="refused-request-#{refused_request.id}.txt")

    get source_refused_request_body_path(@source, refused_request)

    assert_equal body, response.body.b
    assert_equal "text/plain", response.media_type
    assert_operator response.headers["Content-Disposition"], :start_with?, file
  end

  test "a source has no download of a request to another source" do
    @source.receive(Webhook.new(body: "hello"))

    get source_refused_request_body_path(sources(:shop), @source.refused_requests.sole)

    assert_response :not_found
  end

  test "a body that postie did not read is no download" do
    @source.receive(Webhook.new(body: nil, size: 26.megabytes))

    get source_refused_request_body_path(@source, @source.refused_requests.sole)

    assert_response :not_found
  end
end
