require "test_helper"
require "test_helpers/delivery_test_helper"
require "test_helpers/press_test_helper"
require "test_helpers/sns_test_helper"

class SourcesControllerTest < ActionDispatch::IntegrationTest
  include DeliveryTestHelper, PressTestHelper, SnsTestHelper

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

    get sources_path

    assert_equal [ "github GitHub Signature checked", "shop Waits for its first webhook" ],
      css_select(".list-item").map { it.text.squish }
  end

  test "index without sources asks what sends, as the first page of postie does" do
    delete_for_good(*Source.all)
    get sources_path
    assert_select "h1", "What should postie listen to?"
    assert_select ".beacon-choices form"
    assert_select ".empty-state a[href=?]", changes_path(at: "source"), "Changes"
  end

  test "create adds a source and leads to it" do
    assert_difference -> { Source.count } => 1 do
      post sources_path, params: { source: { name: "gitlab", kind: "sns" } }
    end

    assert_equal "sns", Source.find_by!(name: "gitlab").kind
    assert_redirected_to source_path(Source.find_by!(name: "gitlab"))
    assert_equal "Created gitlab.", flash[:notice]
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
    assert_equal [ "GitHub", "Amazon SNS", "Generic webhook" ], css_select("#source_kind option").drop(1).map(&:text)
  end

  test "show has the URL at the host that the user sees" do
    host! "postie.test:8080"
    post session_path, params: { email_address: users(:one).email_address, password: "password" }

    get source_path(@source)

    assert_select "h1", "github"
    assert_select "turbo-cable-stream-source[channel=LiveChannel] ~ * .line", 1, "The page follows what comes in."
    assert_equal [ [ "Webhook URL", "http://postie.test:8080/hooks/#{@source.token}", "Copy the webhook URL" ] ], values
  end

  test "show has the 5 latest events as the wire has them, and leads to all of them" do
    connect(@source, "deploys")
    6.times { |number| @source.receive(Webhook.new(headers: { "x-github-event" => "push" }, body: { ref: "refs/heads/#{number}" }.to_json)) }
    sources(:shop).receive(Webhook.new(body: '"shop"'))

    get source_path(@source)

    assert_equal 5.downto(1).map { "push refs/heads/#{it} deploys Queued" }, css_select(".line").map { it.css("strong, .line-words .mono, .badge").map(&:text).join(" ") }
    assert_equal @source.events.newest_first.first(5).map { event_path(it) }, css_select(".line-link").pluck("href")
    assert_select "a[href=?]", wire_path(source_id: @source, anchor: "events"), "All events"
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
  end

  test "show without events says how to get one, and has the URL to copy as what to do now" do
    Event.delete_all

    get source_path(@source)

    assert_select ".list-item", /Latest events\s+None yet\. The next webhook shows up here by itself\./
    assert_select ".facts", /No event yet/
    assert_select "a", text: "All events", count: 0
    assert_equal [ "Copy the webhook URL" ], leads

    @source.update_columns(created_at: 31.days.ago)
    get source_path(@source)
    assert_select ".list-item", /Latest events\s+None in the last 30 days\./
  end

  test "show says how to set up the sender, also after its first event, and offers the sample of its kind" do
    sources(:shop).update!(kind: "sns")
    get source_path(sources(:shop))
    assert_select ".list-body", /In Amazon SNS, add a subscription to the topic/

    get source_path(@source)
    assert_select ".disclosure", /How to send to it.*In a repository on GitHub.*Paste this URL as the Payload URL\. .*A sample is an event like any other/m
    assert_select "form[action=?] button", source_samples_path(@source), "Send a sample"

    @source.update_columns(kind: nil)
    get source_path(@source)
    assert_select ".disclosure", /The first webhook that postie accepts tells it/
    assert_select ".menu form button", Source::Kind::ALL.size
  end

  test "show has the secret that waits for GitHub, says when the check starts, and why it has not" do
    source = Source.create!(name: "Shop repository", kind: "github")
    receive = ->(secret) { source.receive(Source::GithubSignature.sign(Webhook.new(headers: { "x-github-event" => "ping" }, body: "{}"), secret)) }

    get source_path(source)
    assert_equal [ "Signing secret", source.signing_secret, "Copy the signing secret" ], values.last
    source.receive(source.sample(source.sender))
    get source_path(source)
    assert_equal [ [ "Copy the webhook URL" ], [ "Webhook URL", "Signature check", "Signing secret", "Latest events" ] ], [ leads, rows ], "GitHub has neither yet"
    assert_select ".list-body", /Paste this URL as the Payload URL, and the signing secret as the Secret\./
    assert_select "#source_signature_check_hint", "Off drops the signing secret, so the check does not start by itself."
    assert_select "#signature_check_source_#{source.id}", /Off.*The check starts by itself with the first webhook that is signed with the secret below\./m

    source.receive(Webhook.new(headers: { "x-github-event" => "ping" }, body: "{}"))
    get source_path(source)
    assert_select "#signature_check_source_#{source.id}", { text: /another secret/, count: 0 }, "a person can leave the secret out"

    receive.("another secret")
    get source_path(source)
    assert_select "#signature_check_source_#{source.id}", /Off.*signed with another secret, so the check has not started\. Copy the secret below to GitHub again\./m
    assert_equal [ "Copy the signing secret" ], leads

    receive.(source.signing_secret)
    get source_path(source)
    assert_select "#signature_check_source_#{source.id}", /On.*postie answers 401/m

    source.reload.receive(Webhook.new(headers: { "x-github-event" => "ping" }, body: "{}"))
    get source_path(source)
    assert_select ".list-item", /header is missing\. It cannot come in now\. If it came from another repository, give that repository the signing secret too\./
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

  test "show takes the secret of a sender in place of the one that postie made, and never has it back" do
    @source.update!(signature_check: "github")
    get source_path(@source)
    assert_select ".field-label", "Secret of the sender"
    assert_select ".field-hint", /When the sender has a secret already, paste it here\. It replaces the one that postie made\./

    @source.paste_signing_secret("a readable secret")
    get source_path(@source)
    assert_select ".list-item", /Signature check\s+On/
    assert_equal [ "Webhook URL", "Latest events", "Signature check" ], rows
    assert_select ".field-hint", /postie has one, and does not show it again/
    assert_no_match "a readable secret", response.body
  end

  test "show says what a sender of Standard Webhooks does with the secret, and what to do when it has another one, or signs in another way" do
    shop = sources(:shop).tap { it.update!(signature_check: "generic") }
    refused = -> { get(source_path(shop)) && css_select(".list-item").find { it.text.include?("Refused requests") }.text.squish }

    another_secret = StandardWebhooks.new_secret
    headers = StandardWebhooks.headers(id: "msg_1", body: "{}", secret: another_secret)
    shop.receive(Webhook.new(headers:, body: "{}"))
    assert_match(/The signature did not match\. It cannot come in now\. If the sender signs with a secret of its own, paste it/, refused.call)
    assert_select "a[href=?]", "https://www.standardwebhooks.com", "Standard Webhooks"

    shop.receive(Webhook.new(body: "{}"))
    shop.paste_signing_secret(StandardWebhooks.new_secret)
    assert_match(/The webhook-id header is missing\. None of them can come in now\. The sender may not follow Standard Webhooks\. If it does not, turn the signature check off\. See all 2/, refused.call)
    assert_select "a[href=?]", "https://www.standardwebhooks.com", "Standard Webhooks"

    shop.receive(Webhook.new(headers: StandardWebhooks.headers(id: "msg_1", body: "{}", secret: shop.signing_secret, at: 1.hour.ago), body: "{}"))
    assert_match(/before the webhook came\. None of them can come in now\. See all 3/, refused.call)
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

    @source.update!(signature_check: "github")
    get source_path(@source)
    assert_select "#source_signature_check_hint", "Another choice, also Off, drops the secret for good."

    @source.receive(Webhook.new(body: "{}"))
    get source_path(@source)
    assert_select "#source_signature_check_hint", /Off lets in the request that the check refused, even when forged\./

    @source.receive(Webhook.new(body: "{}"))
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

    @source.update!(kind: "sns")
    get source_path(@source)
    assert_select ".list-item", /URL check\s+No check has passed yet\. Amazon SNS sends a confirmation to this URL/

    %w[ UnsubscribeConfirmation SubscriptionConfirmation ].each { |type| @source.receive(sns_webhook(type)) }
    @source.url_checks.last.give_up_confirming(UrlCheck::Unconfirmed.new("postie tried, and got no answer."))
    get source_path(@source)
    assert_select ".list-item", /URL check\s+Failed\s+It asked postie to confirm a subscription to deploys of the AWS account 123456789012\. postie tried, and got no answer\. .* The check came just now, and postie answered 200\./
    assert_select ".disclosure", /How Amazon SNS checks it, and 1 earlier check\s+Amazon SNS sends a confirmation to this URL/
    assert_equal [ "Amazon SNS: POST, answered 200. It says that the subscription to deploys ended, so nothing more comes from it." ], css_select(".checks li > span:last-child").map(&:text)
    assert_select ".checks svg[aria-label=Passed]"
  end

  test "show says what to do about a confirmation, and about a message, that postie could not check" do
    @source.update!(kind: "sns")
    aws.pages.clear

    @source.receive(notification)
    get source_path(@source)
    assert_select ".list-item", /Refused requests\s+1 in the last 7 days, just now\. postie needs a certificate from .* let in the ones that did not come again\.\s+See it\s*Let 1 in/m

    @source.receive(confirmation)
    get source_path(@source)
    assert_select ".list-item", /Refused requests.* Once postie can reach that server, request the confirmation again in Amazon SNS\./m
    assert_select ".list-item", /URL check\s+No check has passed yet\./

    @source.receive(Webhook.new(body: "{}"))
    get source_path(@source)
    assert_select ".list-item", { text: /can come in now\. It becomes an event/, count: 0 }, "Nobody knows that yet."
    get wire_path
    assert_select "[id^=refusal]", /This is not a message as Amazon SNS sends it\./
  end

  test "show offers no other check for a source whose sender signs with a certificate" do
    get source_path(@source)
    assert_select "form[action=?]", source_signature_check_path(@source)

    @source.update!(kind: "sns")
    get source_path(@source)
    assert_select ".list-item", /Signature check\s+On\s+The AWS account of the first message is the only one/
    assert_select "form[action=?]", source_signature_check_path(@source), count: 0
  end

  test "show names the AWS account that can send to it, and says what to do about another one" do
    @source.update!(kind: "sns")
    @source.receive(notification)
    get source_path(@source)
    assert_select ".list-item", /Signature check\s+On\s+Only the AWS account 123456789012 can send to the URL\./
    assert_select "dialog", /decides which AWS account can send to it\. While the old one works, it takes messages of the account 123456789012 only\./

    @source.reload.receive(confirmation(TopicArn: "arn:aws:sns:us-west-2:210987654321:alarms"))
    get source_path(@source)
    assert_select ".list-item", /It is from the AWS account 210987654321, .*Make another source for that account\. Or, if it is the right one for this source, replace the URL here/m
  end

  test "show says when postie has not confirmed a subscription yet" do
    @source.update!(kind: "sns")
    @source.receive(confirmation)

    get source_path(@source)

    assert_select ".list-item", /URL check\s+Waits\s+It asked postie to confirm a subscription to deploys of the AWS account 123456789012\./
    assert_no_match "2336412f", response.body
  end

  test "show offers to make it the source whose check it refused, and first of all while its own sender sent nothing" do
    @source.receive(confirmation)
    get source_path(@source)
    assert_select ".list-item", /Refused requests\s+1 in the last 7 days, just now\..*It cannot come in now\. It was a check of the URL, not a webhook\./m

    @source.receive(Webhook.new(request_method: "GET"))
    get source_path(@source)
    assert_select ".list-item", /2 in the last 7 days, the newest just now\. Send the webhook with POST\.\s+None of them can come in now\./
    assert_select ".alert", /Amazon SNS seems to check this URL\..*Switch to Amazon SNS/m
    assert_equal [ "Webhook URL", "Latest events", "Signature check", "Refused requests" ], rows
    assert_empty leads

    Event.delete_all
    @source.receive(@source.sample(@source.sender))
    get source_path(@source)
    assert_equal [ "Webhook URL", "Refused requests", "Signature check", "Latest events" ], rows
    assert_equal [ "Switch to Amazon SNS" ], leads

    press "Switch to Amazon SNS"
    assert_equal "sns", @source.reload.kind
    get source_path(@source)
    assert_select ".alert", text: /seems to check this URL/, count: 0
  end

  test "show has no refused requests until there is one" do
    get source_path(@source)
    assert_not_includes rows, "Refused requests"

    @source.receive(Webhook.new(body: "hello"))
    get source_path(@source)
    assert_select ".list-item", /1 in the last 7 days, just now\. The body is not JSON in UTF-8\.\s+It cannot come in now\./
    assert_select "a[href=?]", source_refused_request_path(@source, @source.refused_requests.sole), "See it"
    assert_select "button", text: /Let \d+ in/, count: 0

    Event.delete_all
    get source_path(@source)
    assert_equal [ "Copy the webhook URL" ], leads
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

  test "show does not warn of forged requests while the signature check is on" do
    @source.update!(signature_check: "github")
    @source.receive(Webhook.new(body: "{}"))
    @source.refused_requests.update_all(passes: true)

    get source_path(@source)

    assert_select ".list-item", /1 of 1 can come in now\. It becomes an event\./
    assert_select ".warning", false
  end

  {
    "that is too large" => [
      { size: 26.megabytes, body: nil },
      "It cannot come in now. postie keeps only the headers of a body this large."
    ],
    "of an unknown type" => [
      { headers: { "content-type" => "application/xml" }, body: "<a/>" },
      "It cannot come in now. Ask the sender for JSON, form fields or plain text."
    ]
  }.each do |name, (request, advice)|
    test "show says what to do about a request #{name}" do
      @source.receive(Webhook.new(**request))

      get source_path(@source)

      assert_select ".list-item .note", advice
    end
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
    @source.update!(signature_check: "github")

    patch source_path(@source), params: { source: { name: "github", kind: "sns" } }

    assert_equal [ "sns", nil ], @source.reload.values_at(:kind, :signature_check)
    assert_equal "Saved github. postie checks no signatures now, because that check was for another service.", flash[:notice]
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
    assert_equal "Deleted github.", flash[:notice]
    assert_not_includes Source.staying, @source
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
