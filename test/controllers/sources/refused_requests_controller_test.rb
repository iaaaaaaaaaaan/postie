require "test_helper"

class Sources::RefusedRequestsControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:one)
    @source = sources(:github)
  end

  test "index lists the refused requests of one source, newest first" do
    [ "a", "bb" ].each { |body| @source.receive(Webhook.new(body:)) }
    sources(:shop).receive(Webhook.new(body: "ccc"))
    @source.refused_requests.first.update!(passes: true)

    get source_refused_requests_path(@source)

    titles = css_select(".disclosure-title").map { |title| title.text.squish }
    assert_match(/ Fails now The body is not JSON in UTF-8\.\z/, titles.first)
    assert_match(/ Passes now The body is not JSON in UTF-8\.\z/, titles.last)

    assert_equal @source.refused_requests.newest_first.map { source_refused_request_path(@source, it) }, css_select(".disclosure a").pluck("href")
  end

  test "index without refused requests says so, and leads back to the source" do
    get source_refused_requests_path(@source)

    assert_select "h1", "No refused requests"
    assert_select ".empty-state", /postie refused no request to github in the last 7 days\./
    assert_select ".empty-state a[href=?]", source_path(@source), "Open source"
  end

  test "show has the request and why postie refused it" do
    @source.update!(signature_check: "github")
    @source.receive(Webhook.new(query_string: "a=1", headers: { "x-name" => "<b>" }, body: '{"b":"<b>"}'))

    get source_refused_request_path(@source, @source.refused_requests.sole)

    assert_equal [ [ "Request", "POST ?a=1" ], [ "Size", "11 Bytes" ], [ "Answer", "401" ], [ "Reason", "The x-hub-signature-256 header is missing." ], [ "Now", "Fails" ], [ "x-name", "<b>" ] ],
      css_select(".attributes-item").map { |item| item.css("dt, dd").map(&:text) }.drop(2)
    assert_equal "{\n  \"b\": \"<b>\"\n}", css_select(".code-block code").text

    @source.update!(signature_check: nil)
    get source_refused_request_path(@source, @source.refused_requests.sole)
    assert_select ".badge", "Passes"
  end

  test "show leads back to the refused requests of its source" do
    @source.receive(Webhook.new(body: "hello"))

    get source_refused_request_path(@source, @source.refused_requests.sole)

    assert_select ".page-header a[href=?]", source_refused_requests_path(@source), "Back to the refused requests"
  end

  test "a body that is too deep is on the pages of the source and of the request" do
    body = "[" * 5_000 + "]" * 5_000
    @source.receive(Webhook.new(headers: { "content-type" => "application/json" }, body:))

    get source_path(@source)
    assert_select ".panel", /The JSON has more than 90 levels inside each other/

    get source_refused_request_path(@source, @source.refused_requests.sole)
    assert_equal body, css_select(".code-block code").first.text
  end

  { "\xFF<script>" => "�<script>", "[#{"7" * 1_001}]" => "[#{"7" * 1_001}]", "" => "The request has no body.", nil => "postie did not read the body, because it is over the limit." }.each do |body, shown|
    test "show has #{body.inspect.truncate(30)} as a body" do
      @source.receive(Webhook.new(body:, size: body ? body.bytesize : Webhook::MAX_BODY_SIZE + 1))

      get source_refused_request_path(@source, @source.refused_requests.sole)

      assert_equal shown, (css_select(".code-block code").first || css_select("turbo-frame > p").first).text
    end
  end

  test "show has the start of a large body as it came, however deep its lists are, and the way to all of it" do
    body = "[" * 88 + "1," * 100.kilobytes + "1" + "]" * 88
    @source.receive(Webhook.new(request_method: "PUT", body:))
    refused_request = @source.refused_requests.sole

    get source_refused_request_path(@source, refused_request)

    assert_equal body.first(128.kilobytes), css_select("pre code").text
    note = "Here are the first 128 KB of its 200 KB, as they came. The download has all of it."
    assert_equal note, css_select(".panel .note").text.squish
    assert_select ".panel a[href=?]", source_refused_request_body_path(@source, refused_request), "Download"
  end

  test "show finds no request of another source" do
    @source.receive(Webhook.new(body: "hello"))

    get source_refused_request_path(sources(:shop), @source.refused_requests.sole)

    assert_response :not_found
  end
end
