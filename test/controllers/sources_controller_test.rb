require "test_helper"
require "test_helpers/delivery_test_helper"
require "test_helpers/press_test_helper"

class SourcesControllerTest < ActionDispatch::IntegrationTest
  include DeliveryTestHelper, PressTestHelper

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
      css_select(".list-item").map { it.text.squish }
  end

  test "index without sources asks what the first page of postie asks, and an answer makes the source" do
    Source.delete_all
    get root_path
    asked = css_select(".beacon-choices .button").map(&:text)

    get sources_path
    assert_select "h1", "What should postie listen to?"
    assert_equal asked, css_select(".beacon-choices .button").map(&:text)
    assert_select "main a[href=?]", new_watch_path, "Watch a URL"

    press "Stripe"
    assert_equal [ "Stripe", "stripe" ], Source.sole.then { [ it.name, it.kind ] }

    Source.sole.destroy!
    get sources_path
    assert_select ".empty-state a[href=?]", changes_path(at: "source"), "Changes"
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

  test "show has the URL at the host that the user sees" do
    host! "postie.test:8080"
    post session_path, params: { email_address: users(:one).email_address, password: "password" }

    get source_path(@source)

    assert_select "h1", "github"
    assert_select "[data-controller=live] .line", 1, "The page follows what comes in."
    assert_equal [ [ "Webhook URL", "http://postie.test:8080/hooks/#{@source.token}", "Copy the webhook URL" ] ], values
  end

  test "show has the 5 latest events as the wire has them, and leads to all of them" do
    connect(@source, "deploys")
    6.times { |number| @source.receive(Webhook.new(headers: { "x-github-event" => "push" }, body: { ref: "refs/heads/#{number}" }.to_json)) }
    sources(:shop).receive(Webhook.new(body: '"shop"'))

    get source_path(@source)

    assert_equal 5.downto(1).map { "push refs/heads/#{it} deploys Queued" }, css_select(".line").map { it.css("strong, .line-detail, .badge").map(&:text).join(" ") }
    assert_equal @source.events.newest_first.first(5).map { event_path(it) }, css_select(".line-link").pluck("href")
    assert_select "a[href=?]", root_path(source_id: @source, anchor: "events"), "All events"
    assert_select ".facts", /Last event just now/
    assert_select "a", text: "Connect it", count: 0
  end

  test "show says once that nothing takes the events, and leads to a connection, unless the source is about to go" do
    @source.receive(Webhook.new(body: "{}"))

    get source_path(@source)
    assert_select ".list-item", /Latest events\s+Not connected/
    assert_select ".line .badge", false
    assert_select "a[href=?]", new_connection_path(source_id: @source), "Connect it"

    connection = connect(@source, "deploys")
    @source.receive(Webhook.new(body: "{}"))
    connection.destroy!
    get source_path(@source)
    assert_equal [ "Connection deleted", "Not connected" ], css_select(".line .badge").map(&:text).uniq
    assert_select "a", "Connect it"

    @source.delete_later
    get source_path(@source)
    assert_select "a", text: "Connect it", count: 0
  end

  test "show without events says how to get one, and has the URL to copy as what to do now" do
    Event.delete_all

    get source_path(@source)

    assert_select ".list-item", /Latest events\s+None yet\. The next webhook shows up here by itself\./
    assert_select ".facts", /No event yet/
    assert_select "a", text: "All events", count: 0
    assert_equal [ "Copy the webhook URL" ], leads

    @source.update_columns(created_at: 91.days.ago)
    get source_path(@source)
    assert_select ".list-item", /Latest events\s+None in the last 90 days\./
  end

  test "show says how to set up the sender, also after its first event, and offers the sample of its kind" do
    sources(:shop).update!(kind: "twilio")
    get source_path(sources(:shop))
    assert_select ".list-body", /In the Twilio Console, set this URL/

    get source_path(@source)
    assert_select ".disclosure", /How to send to it.*In the settings of a repository on GitHub.*A sample is an event like any other/m
    assert_select "form[action=?] button", source_samples_path(@source), "Send a sample"

    @source.update_columns(kind: nil)
    get source_path(@source)
    assert_select ".disclosure", /The first webhook that postie accepts tells it/
    assert_select ".menu form button", Source::Kind::ALL.size
  end

  test "show has the secret that postie made, and it is what to copy now until the sender signs with it" do
    @source.update!(signature_check: "github")

    get source_path(@source)
    assert_equal [ "Signing secret", @source.signing_secret, "Copy the signing secret" ], values.last
    assert_select ".list-body", "In GitHub, paste it as the Secret of the webhook."
    assert_select "#source_signature_check option[selected]", "GitHub"
    assert_equal [ "Copy the signing secret" ], leads
    assert_equal [ "Webhook URL", "Signature check", "Signing secret", "Latest events" ], rows

    @source.receive(@source.sample(@source.sender).then { |sample| Webhook.new(headers: sample.headers.except("user-agent"), body: sample.body) })
    get source_path(@source)
    assert_empty leads
    assert_equal [ "Webhook URL", "Latest events", "Signature check", "Signing secret" ], rows
  end

  test "show asks for the secret that the sender made, and never has it back" do
    @source.update!(signature_check: "stripe")
    get source_path(@source)
    assert_select ".list-item", /Signature check\s+Needs a secret\s+postie answers 401 to every webhook until it has the secret, and keeps the request\..*The endpoint's signing secret/m
    assert_equal [ "Webhook URL", "Signature check", "Latest events" ], rows
    assert_equal [ "Save secret" ], leads
    assert_select "button", text: "Send one with a wrong signature", count: 0

    @source.paste_signing_secret("whsec_readable")
    get source_path(@source)
    assert_select ".list-item", /Signature check\s+On/
    assert_equal [ "Webhook URL", "Latest events", "Signature check" ], rows
    assert_select ".field-hint", /postie has one, and does not show it again/
    assert_no_match "whsec_readable", response.body
    assert_select "button", "Send one with a wrong signature"
  end

  test "show says what keeps strangers out: the URL, or the signature check" do
    get source_path(@source)
    assert_select ".list-item", /Signature check\s+Off\s+Anyone who has the URL can send events, so keep it secret\./

    @source.update!(signature_check: "github")
    get source_path(@source)
    assert_select ".list-item", /Signature check\s+On\s+postie answers 401 to a webhook whose x-hub-signature-256 does not match\. It makes no event, and keeps the request for 7 days\./
  end

  test "show warns of what another signature check drops, and of what it lets in" do
    get source_path(@source)
    assert_select "#source_signature_check_hint", false

    @source.update!(signature_check: "stripe")
    get source_path(@source)
    assert_select "#source_signature_check_hint", false

    @source.paste_signing_secret("whsec_test")
    get source_path(@source)
    assert_select "#source_signature_check_hint", "Another choice, also Off, drops the secret for good."

    2.times { @source.receive(Webhook.new(body: "{}")) }
    @source.receive(Webhook.new(body: "hello"))
    get source_path(@source)
    assert_select "#source_signature_check_hint", /Off lets in all 2 requests that the check refused, even when forged\./
    assert_select ".warning", false

    @source.update!(signature_check: nil)
    get source_path(@source)
    assert_select ".warning", "postie cannot tell which ones are forged. They pass only because the signature check is off."
  end

  test "show has what the sender checks the URL with, and how postie answered" do
    get source_path(@source)
    assert_not_includes rows, "URL check"

    @source.update!(kind: "meta")
    get source_path(@source)
    assert_select ".list-item", /URL check\s+No check has come yet\. Meta checks this URL with a GET request/
    assert_includes values, [ "Verify token", @source.verify_token, "Copy the verify token" ]

    @source.check_url
    @source.receive(Webhook.new(request_method: "GET", query_string: "hub.mode=subscribe&hub.verify_token=another"))
    get source_path(@source)
    assert_select ".list-item", /URL check\s+Failed\s+The verify token was not the one of this source\. Paste the one above into Meta, and verify again\. The check came just now, and postie answered 403\./
    assert_select ".disclosure", /How Meta checks it, and 1 earlier check\s+Meta checks this URL with a GET request/
    assert_equal [ "Meta: GET, answered 200. Sent from this page. The verify token was right, so postie sent the challenge back." ], css_select(".checks li > span:last-child").map(&:text)
    assert_select ".checks svg[aria-label=Passed]"
  end

  test "show says when postie has not confirmed a subscription yet" do
    @source.update!(kind: "sns")
    @source.receive(Webhook.new(headers: { "x-amz-sns-message-type" => "SubscriptionConfirmation" }, body: { TopicArn: "arn:aws:sns:us-west-2:123456789012:deploys", Token: "2336412f" }.to_json))

    get source_path(@source)

    assert_select ".list-item", /URL check\s+Waits\s+It asked postie to confirm a subscription to deploys at AWS\./
    assert_select "button", text: /'s check/, count: 0
    assert_no_match "2336412f", response.body
  end

  test "show asks for no secret where the sender brings it" do
    @source.update!(kind: "asana", signature_check: "asana", signing_secret: "a secret")
    @source.receive(Webhook.new(headers: { "x-hook-signature" => "wrong" }, body: "{}"))

    get source_path(@source)

    assert_select ".list-item", /Refused requests.*It cannot come in now\. Make the webhook in Asana again, and postie takes its secret\./m
  end

  test "show offers to make it the source whose check it refused, and first of all while its own sender sent nothing" do
    @source.receive(Webhook.new(request_method: "HEAD"))
    get source_path(@source)
    assert_select ".list-item", /Refused requests\s+1 in the last 7 days, just now\..*It cannot come in now\. It was a check of the URL, not a webhook\./m

    @source.receive(Webhook.new(request_method: "GET"))
    get source_path(@source)
    assert_select ".list-item", /2 in the last 7 days, the newest just now\. Send the webhook with POST\.\s+None of them can come in now\./
    assert_select ".alert", /Trello seems to check this URL\..*Make it a Trello source/m
    assert_equal [ "Webhook URL", "Latest events", "Signature check", "Refused requests" ], rows
    assert_empty leads

    Event.delete_all
    @source.receive(@source.sample(@source.sender))
    get source_path(@source)
    assert_equal [ "Webhook URL", "Refused requests", "Signature check", "Latest events" ], rows
    assert_equal [ "Make it a Trello source" ], leads

    press "Make it a Trello source"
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
    assert_select ".list-item", /Needs a secret\s+postie answers 401 to every webhook until it has the secret, and keeps the request\. Make the webhook in Asana again, and postie takes its secret\./
    assert_select "input[type=password]", false

    @source.receive(Webhook.new(headers: { "x-hook-secret" => "b537207f" }, body: ""))
    get source_path(@source)
    assert_select ".disclosure-of-row", /postie has the secret from the check of the URL, and takes no other one\./
    assert_no_match "b537207f", response.body
  end

  test "show has no refused requests until there is one" do
    get source_path(@source)
    assert_not_includes rows, "Refused requests"

    @source.receive(Webhook.new(body: "hello"))
    get source_path(@source)
    assert_select ".list-item", /1 in the last 7 days, just now\. The body is not JSON in UTF-8\.\s+It cannot come in now\./
    assert_select "a[href=?]", source_refused_request_path(@source, @source.refused_requests.sole), "See it"
    assert_select "button", text: /Let \d+ in/, count: 0

    travel(7.days + 1.minute) do
      sign_in_as users(:one)
      get source_path(@source)
    end
    assert_not_includes rows, "Refused requests"
  end

  test "show says how many refused requests pass now, before the latest events" do
    @source.update!(signature_check: "github")
    6.times { |number| @source.receive(Webhook.new(body: number.to_s)) }
    @source.receive(Webhook.new(body: "hello"))
    @source.update!(signature_check: nil)

    get source_path(@source)

    assert_select ".list-item", /6 of 7 can come in now\. They become events, oldest first\. The ones that still fail stay here\./
    assert_select "form[action=?] button", source_admission_path(@source), "Let 6 in"
    assert_select "a[href=?]", source_refused_requests_path(@source), "See all 7"
    assert_equal [ "Webhook URL", "Refused requests", "Signature check", "Latest events" ], rows
    assert_equal [ "Let 6 in" ], leads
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
    assert_equal "Deleting github.", flash[:notice]
    assert_equal 2, Source.count

    travel 31.seconds
    perform_enqueued_jobs
    assert_equal [ sources(:shop) ], Source.all
  end

  private
    # The parts of the page, in their order.
    def rows = css_select(".list-title h2").map(&:text)

    # What a person takes elsewhere: its name, the value, and what the button beside it says.
    def values
      css_select(".list-item[data-controller=clipboard]").map { |row| [ row.at_css("h2").text, row.at_css("code[data-clipboard-target=source]").text, row.at_css(".copy-button")["aria-label"] ] }
    end

    # What the page says to press now. A dialog has its own.
    def leads
      css_select(".button-primary").reject { it.ancestors("dialog").any? }.map { it["aria-label"] || it.text.squish }
    end
end
