require "test_helper"
require "test_helpers/mail_test_helper"

class MailboxesControllerTest < ActionDispatch::IntegrationTest
  include MailTestHelper

  setup { sign_in_as users(:one) }
  teardown { Rails.configuration.x.inbound_mail.domain = "in.example.com" }

  test "a person gets an address for a service" do
    get new_source_path
    assert_select "a[href=?]:not([aria-current])", new_mailbox_path, "By mail"

    get new_mailbox_path
    assert_select "a[aria-current=page]", "By mail"
    assert_select "nav.shell-nav [aria-current=page]", /Sources/

    post mailboxes_path, params: { source: { name: "Device alerts" } }
    source = Source.find_by!(name: "Device alerts")
    assert_redirected_to source_path(source)
    follow_redirect!

    assert_match(/\A[a-z0-9]{24}@in\.example\.com\z/, source.mail_address)
    assert_select ".code-block code", source.mail_address
    assert_select ".badge", "No mail yet"
    assert_select "main", /Send a mail to the address from your own mailbox/
    assert_select "code", rails_relay_inbound_emails_url
    assert_no_match %r{/hooks/}, response.body
  end

  test "create leads to the wire while no event has ever come" do
    Event.delete_all

    post mailboxes_path, params: { source: { name: "Device alerts" } }
    assert_redirected_to root_path
    follow_redirect!

    assert_select "[role=status]", "Listening for the first mail to Device alerts"
  end

  test "create says what is wrong" do
    assert_no_difference(-> { Source.count }) { post mailboxes_path, params: { source: { name: " " } } }

    assert_response :unprocessable_content
    assert_select "#source_name_error"
  end

  test "without a mail server postie gives no address, and says what to set up" do
    source = mail_source
    Rails.configuration.x.inbound_mail.domain = nil

    get new_mailbox_path
    assert_select "main form", false
    assert_select ".alert", /postie gets no mail yet/
    assert_equal 4, css_select(".steps li").size
    assert_select ".steps code", "INBOUND_MAIL_INGRESS"

    get source_path(source)
    assert_select ".alert", /postie gets no mail yet/
    assert_select "button", text: "Replace address", count: 0
    assert_no_match source.token, response.body

    get sources_path
    assert_select ".list-item", /Device alerts\s+Mail\s+Gets no mail/
  end

  test "the page of a source says when mail came last, and shows what postie refused" do
    source = mail_source
    source.receive_sample(Source::Kind::MAIL)
    get source_path(source)
    assert_select ".badge", "No mail yet"

    receive(source, "I am away.", "Auto-Submitted": "auto-replied")
    get source_path(source)
    assert_select ".badge", "Works"
    assert_select ".panel", /1 mail refused in the last 7 days\. .*It is an automatic answer to another mail/m
    assert_select "button", text: /Let in/, count: 0

    get source_refused_requests_path(source)
    assert_select "h1", "Refused mails of Device alerts"
    assert_select ".log-row td", /It is an automatic answer/
    assert_select ".badge", false

    get source_refused_request_path(source, source.refused_requests.sole)
    assert_select "h1", /Refused mail \d+/
    assert_equal [ "Received (UTC)", "Source", "Size", "Reason" ], css_select(".attributes-item dt").map(&:text).first(4)
    assert_select ".code-block code", /I am away/
  end

  test "a refused mail without a body says that postie kept only its headers" do
    source = mail_source
    receive(source, "x", "X-Loop": ApplicationMailer.host)

    get source_refused_request_path(source, source.refused_requests.sole)
    assert_select "main", /postie kept only the headers of this mail/
  end

  test "an event says that it came by mail" do
    source = mail_source

    get event_path(receive(source))
    assert_select "main", /It came by mail\. postie stored it at/

    get event_path(source.receive_sample(Source::Kind::MAIL))
    assert_select "main", /postie made this sample itself, and stored it at/
  end

  test "an event says that it is a repeat, also when its mail has no id" do
    source = mail_source

    get event_path([ receive(source), receive(source) ].last)
    assert_select "main", /got the same id, <1@mdm\.example\.com>, within 7 days/

    get event_path([ receive(source, "Message-ID": nil), receive(source, "Message-ID": nil) ].last)
    assert_select "main", /got the same mail within 7 days/
  end

  test "a person replaces the address, and the old one works for as long as they say" do
    source = mail_source
    old = source.mail_address

    patch source_token_path(source), params: { keep: "day" }
    assert_match(/\AReplaced the address of Device alerts\./, flash[:notice])
    follow_redirect!

    assert_not_equal old, source.reload.mail_address
    assert_select ".code-block code", source.mail_address
    assert_select ".panel", /old address/i
    assert_equal [ source ], InboundMail.receive(mail_to(source, To: old)).map(&:source)
  end

  test "the page of a source that gets mail says who replaced its address, and counts down to its deletion" do
    source = mail_source
    patch source_token_path(source), params: { keep: "day" }
    get source_path(source)
    assert_select "#newest-change", /Address replaced by one@example\.com/

    source.delete_later
    get source_path(source)
    assert_select ".going", /Device alerts is deleted in/
  end

  test "a source that gets mail stays one, and no other source becomes one" do
    source = mail_source

    get edit_source_path(source)
    assert_select "select[name='source[kind]']", false
    patch source_path(source), params: { source: { name: "Alerts", kind: "github" } }
    assert_response :unprocessable_content
    patch source_path(sources(:shop)), params: { source: { kind: "mail" } }
    assert_response :unprocessable_content

    assert_equal [ "mail", "generic" ], [ source, sources(:shop) ].map { it.reload.kind }
  end

  test "a source gets a sample of its own kind, whatever the request asks for" do
    source, webhooks, open = mail_source, sources(:github), sources(:shop)
    open.update_columns(kind: nil)

    post source_samples_path(source, kind: "github")
    assert_match(/\ANon-compliance/, source.events.sole.name)
    post source_samples_path(webhooks, kind: "mail")
    assert_equal "POST", webhooks.events.order(:id).last.request_method
    post source_samples_path(open, kind: "mail")
    assert_response :bad_request
    assert_empty open.events
  end

  test "the editor of a connection gets the address, and not a URL" do
    source = mail_source

    get source_events_path(source), as: :json
    assert_equal [ "mail", nil, source.mail_address ], response.parsed_body.values_at("kind", "hook_url", "mail_address")
  end
end
