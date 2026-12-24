require "test_helper"

class SourcesControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:one)
    @source = sources(:github)
  end

  test "index links to every source, by name" do
    get sources_path

    assert_equal [ [ "github", source_path(@source) ], [ "shop", source_path(sources(:shop)) ] ],
      css_select(".list a").map { |link| [ link.text, link["href"] ] }
    assert_select ".empty-state", false
    assert_select "nav [aria-current=page]", /Sources/
  end

  test "index says what sends to each source, and whether postie checks signatures" do
    @source.update!(signature_check: "github")
    sources(:shop).update_columns(kind: nil)
    Source.create!(name: "store", kind: "shopify", signature_check: "shopify")

    get sources_path

    assert_equal [ "github GitHub Signature checked", "shop Waits for its first webhook", "store Shopify Needs a secret" ],
      css_select(".list-item").map { |item| item.css("> :not(.list-details)").map(&:text).join(" ").squish }
  end

  test "index without sources says what a source is for" do
    Source.delete_all

    get sources_path

    assert_select ".empty-state", /No sources yet.*receives webhooks/m
    assert_select "a[href=?]", new_source_path
  end

  test "create adds a source and leads to it" do
    assert_difference -> { Source.count } => 1 do
      post sources_path, params: { source: { name: "gitlab", kind: "stripe" } }
    end

    assert_equal "stripe", Source.find_by!(name: "gitlab").kind
    assert_redirected_to source_path(Source.find_by!(name: "gitlab"))
    assert_equal "Created gitlab.", flash[:notice]
  end

  test "create leads to the wire while no event has ever come" do
    Event.delete_all

    post sources_path, params: { source: { name: "gitlab", kind: "stripe" } }

    assert_redirected_to root_path
  end

  test "create does not set the token or the secret" do
    post sources_path, params: { source: { name: "gitlab", token: "a chosen token", signing_secret: "a chosen secret" } }

    source = Source.find_by!(name: "gitlab")
    assert_not_equal "a chosen token", source.token
    assert_nil source.signing_secret
  end

  test "create without a name" do
    assert_no_difference -> { Source.count } do
      post sources_path, params: { source: { name: " " } }
    end

    assert_response :unprocessable_content
    assert_select "#source_name_error", "Name can't be blank"
  end

  test "a new source needs a kind, unless it is the first" do
    get new_source_path
    assert_select "#source_name:not([value])"
    assert_select "#source_kind[required] option:first-child[value='']", "Pick one"

    Source.delete_all
    get new_source_path
    assert_select "#source_name[value=Webhooks]"
    assert_select "#source_kind:not([required]) option:first-child[value='']", "Let the first webhook tell"
    assert_equal [ "GitHub", "Stripe", "Shopify", "Trello", "Dropbox", "Meta", "Asana", "Amazon SNS", "Twilio", "Uptime check", "Generic webhook" ], css_select("#source_kind option").drop(1).map(&:text)
  end

  test "show" do
    get source_path(@source)

    assert_select "h1", "github"
    assert_select "a[href=?]", edit_source_path(@source)
    assert_select ".code-block code", hook_url(@source.token)
  end

  test "show has the URL at the host that the user sees" do
    host! "postie.test:8080"
    post session_path, params: { email_address: users(:one).email_address, password: "password" }

    get source_path(@source)

    assert_select ".code-block code", "http://postie.test:8080/hooks/#{@source.token}"
  end

  test "show has the 10 latest events, and leads to all of them" do
    11.times { |number| @source.events.create!(body: number.to_s, headers: {}) }
    sources(:shop).events.create!(body: '"shop"', headers: {})

    get source_path(@source)

    assert_equal 10.downto(1).map(&:to_s), css_select(".log-row td:last-child").map(&:text)
    assert_equal [ event_path(@source.events.last) ] * 2, css_select(".log-row a, .log-details a").first(2).pluck("href")
    assert_select "a[href=?]", root_path(source_id: @source, anchor: "events"), "All events"
  end

  test "show without events says how to get one" do
    Event.delete_all

    get source_path(@source)

    assert_select ".empty-state", /No events yet.*Send a webhook/m
    assert_select "a", text: "All events", count: 0

    @source.update_columns(created_at: 91.days.ago)
    get source_path(@source)
    assert_select ".empty-state-title", "No events in the last 90 days"
  end

  test "show says how to set up the sender, and offers the sample of its kind" do
    sources(:shop).update!(kind: "twilio")
    get source_path(sources(:shop))
    assert_select ".panel p", /In the Twilio Console, set this URL/

    get source_path(@source)
    assert_select "form[action=?] button", source_samples_path(@source), "Send a sample"

    @source.update_columns(kind: nil)
    get source_path(@source)
    assert_select ".panel p", /The first webhook that postie accepts tells it/
    assert_select ".menu form button", Source::Kind::ALL.size
  end

  test "show has the secret that postie made, and where to paste it" do
    @source.update!(signature_check: "github")

    get source_path(@source)

    assert_select ".code-block code", @source.signing_secret
    assert_select "p", "In GitHub, paste it as the Secret of the webhook."
    assert_select "#source_signature_check option[selected]", "GitHub"
  end

  test "show asks for the secret that the sender made, and never has it back" do
    @source.update!(signature_check: "stripe")
    get source_path(@source)
    assert_select ".alert", /postie has no secret yet.*Paste the endpoint's signing secret/m
    assert_select "button", text: "Send one with a wrong signature", count: 0

    @source.paste_signing_secret("whsec_readable")
    get source_path(@source)
    assert_select ".alert", false
    assert_select ".field-hint", /postie has one, and does not show it again/
    assert_no_match "whsec_readable", response.body
    assert_select "button", "Send one with a wrong signature"
  end

  test "show says what keeps strangers out: the URL, or the signature check" do
    get source_path(@source)
    assert_select ".panel p", /Keep the URL secret, because anyone who has it can send events\./

    @source.update!(signature_check: "github")
    get source_path(@source)
    assert_select ".panel p", text: /anyone who has it can send events/, count: 0
    assert_select ".panel p", /The signature check refuses a webhook that the sender did not sign\./
  end

  test "show warns of what another signature check drops, and of what it lets in" do
    get source_path(@source)
    assert_select "#source_signature_check_hint", false

    @source.update!(signature_check: "stripe")
    get source_path(@source)
    assert_select "#source_signature_check_hint", false

    @source.paste_signing_secret("whsec_test")
    get source_path(@source)
    assert_select "#source_signature_check_hint", "Another choice drops the secret for good, and so does turning the check off and on again."

    2.times { @source.receive(Webhook.new(body: "{}")) }
    @source.receive(Webhook.new(body: "hello"))
    get source_path(@source)
    assert_select "#source_signature_check_hint", /Off lets in all 2 requests that the check refused, even when forged\./
    assert_select ".alert", text: /forged/, count: 0

    @source.update!(signature_check: nil)
    get source_path(@source)
    assert_select ".alert", /postie cannot tell which ones are forged\. They pass only because the signature check is off\./
  end

  test "show has what the sender checks the URL with, and how postie answered" do
    get source_path(@source)
    assert_select ".panel-title", text: "URL check", count: 0

    @source.update!(kind: "meta")
    get source_path(@source)
    assert_select ".panel", /URL check.*Meta checks this URL with a GET request.*No check has come yet\./m
    assert_select ".code-block code", @source.verify_token

    @source.check_url
    @source.receive(Webhook.new(request_method: "GET", query_string: "hub.mode=subscribe&hub.verify_token=another"))
    get source_path(@source)
    assert_equal [
      "Meta: GET, answered 403 The verify token was not the one of this source. Paste the one above into Meta, and verify again. Failed",
      "Meta: GET, answered 200 Sent from this page. The verify token was right, so postie sent the challenge back. Passed"
    ], css_select(".list-item").map { |item| item.css("p, .badge").map { it.text.squish }.join(" ") }
  end

  test "show says when postie has not confirmed a subscription yet" do
    @source.update!(kind: "sns")
    @source.receive(Webhook.new(headers: { "x-amz-sns-message-type" => "SubscriptionConfirmation" }, body: { TopicArn: "arn:aws:sns:us-west-2:123456789012:deploys", Token: "2336412f" }.to_json))

    get source_path(@source)

    assert_select ".list-item", /It asked postie to confirm a subscription to deploys at AWS\..*Waits/m
    assert_select "button", text: /'s check/, count: 0
    assert_no_match "2336412f", response.body
  end

  test "show asks for no secret where the sender brings it" do
    @source.update!(kind: "asana", signature_check: "asana", signing_secret: "a secret")
    @source.receive(Webhook.new(headers: { "x-hook-signature" => "wrong" }, body: "{}"))

    get source_path(@source)

    assert_select ".panel", /None of them can come in now\. Make the webhook in Asana again, and postie takes its secret\./
  end

  test "show offers to make it the source whose check it refused" do
    @source.receive(Webhook.new(request_method: "HEAD"))
    get source_path(@source)
    assert_select ".panel", /None of them can come in now\. It was a check of the URL, not a webhook\./

    @source.receive(Webhook.new(request_method: "GET"))
    get source_path(@source)
    assert_select ".panel", /None of them can come in now\. The sender must send with POST\./
    assert_select ".alert", /Trello seems to check this URL\./
    button = css_select("form[action^='#{source_path(@source)}?']").sole
    assert_equal "Make it a Trello source", button.text.squish

    patch button["action"]
    assert_equal "trello", @source.reload.kind
    get source_path(@source)
    assert_select ".alert", text: /seems to check this URL/, count: 0
  end

  test "show offers the check of Asana only to a source that takes its secret, and asks for no secret" do
    get source_path(@source)
    assert_select "#source_signature_check option", text: /Asana/, count: 0

    @source.update!(kind: "asana", signature_check: "asana")
    get source_path(@source)
    assert_select "#source_signature_check option[selected]", "Asana"
    assert_select ".alert", /postie has no secret yet\. Make the webhook in Asana again, and postie takes its secret\./
    assert_select "input[type=password]", false

    @source.receive(Webhook.new(headers: { "x-hook-secret" => "b537207f" }, body: ""))
    get source_path(@source)
    assert_select ".panel p", /postie has the secret from the check of the URL, and takes no other one\./
    assert_no_match "b537207f", response.body
  end

  test "show has no refused requests until there is one" do
    get source_path(@source)
    assert_select ".panel-title", text: "Refused requests", count: 0

    @source.receive(Webhook.new(body: "hello"))
    get source_path(@source)
    assert_select ".panel", /1 request refused in the last 7 days\. .*The body is not JSON in UTF-8\..*None of them can come in now\. The body is not one that postie can read\./m
    assert_select "button", text: /Let \d+ in/, count: 0

    travel(7.days + 1.minute) do
      sign_in_as users(:one)
      get source_path(@source)
    end
    assert_select ".panel-title", text: "Refused requests", count: 0
  end

  test "show has the 5 newest refused requests, and how many pass now" do
    @source.update!(signature_check: "github")
    6.times { |number| @source.receive(Webhook.new(body: number.to_s)) }
    @source.receive(Webhook.new(body: "hello"))
    @source.update!(signature_check: nil)

    get source_path(@source)

    assert_select ".alert", /6 of 7 can come in now\./
    assert_select "form[action=?] button", source_admission_path(@source), "Let 6 in"
    assert_equal [ "Fails 400 5 Bytes The body is not JSON in UTF-8.", *[ "Passes 401 1 Byte The x-hub-signature-256 header is missing." ] * 4 ],
      css_select("[aria-label='Refused requests'] .log-row").map { |row| row.css("td").to_a.values_at(1, 3, 4, 5).map { it.text.strip }.join(" ") }
    assert_select "a[href=?]", source_refused_requests_path(@source), "All refused requests"
  end

  test "update renames a source and keeps its token" do
    get edit_source_path(@source)
    assert_select "#source_name[value=github]"

    assert_no_changes -> { @source.reload.token } do
      patch source_path(@source), params: { source: { name: "gitlab" } }
    end

    assert_redirected_to source_path(@source)
    assert_equal "Saved gitlab.", flash[:notice]
    assert_equal "gitlab", @source.reload.name
  end

  test "update sets what sends to a source" do
    patch source_path(@source), params: { source: { name: "github", kind: "shopify" } }

    assert_equal "shopify", @source.reload.kind
  end

  test "update without a name" do
    patch source_path(@source), params: { source: { name: "" } }

    assert_response :unprocessable_content
    assert_select "#source_name_error", "Name can't be blank"
    assert_equal "github", @source.reload.name
  end

  test "destroy deletes one source" do
    delete source_path(@source)

    assert_redirected_to sources_path
    assert_equal "Deleting github. Undo takes that back.", flash[:notice]
    assert_equal 2, Source.count

    travel 31.seconds
    perform_enqueued_jobs
    assert_equal [ sources(:shop) ], Source.all
  end
end
