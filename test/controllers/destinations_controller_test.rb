require "test_helper"
require "test_helpers/delivery_test_helper"

class DestinationsControllerTest < ActionDispatch::IntegrationTest
  include DeliveryTestHelper

  URL = "https://hooks.slack.com/services/T000/B000/secret"

  setup do
    sign_in_as users(:one)
    @destination = destinations(:deploys)
  end

  test "index links to every destination, by name" do
    alerts = Destination::Slack.create!(name: "alerts", webhook_url: URL)

    get destinations_path

    assert_equal [ [ "alerts", edit_destination_path(alerts) ], [ "deploys", edit_destination_path(@destination) ] ],
      css_select(".list-title a").map { |link| [ link.text, link["href"] ] }
    assert_select ".empty-state", false
    assert_select "nav [aria-current=page]", /Destinations/
  end

  test "index without destinations asks for one, and each answer is a form that postie can send with" do
    Destination.delete_all
    get destinations_path

    assert_select "h1", "Where should postie send?"
    assert_equal Destination.kinds.map { [ it.title, new_destination_path(kind: it.kind) ] }, css_select("main .button").map { [ it.text, it["href"] ] }
    assert_select "main a", text: "Changes", count: 0

    without_mail { get destinations_path }
    assert_select "main .button", text: "Mail", count: 0
  end

  test "an empty list still leads to what became of its destinations" do
    Current.set(actor: users(:one)) { Destination.find_each(&:destroy!) }

    get destinations_path

    assert_select ".empty-state p", "Earlier ones are in Changes."
    assert_select ".empty-state a[href=?]", changes_path(at: "destination"), "Changes"
  end

  test "create adds a destination" do
    get new_destination_path
    assert_response :success

    assert_difference -> { Destination::Slack.count } => 1 do
      post destinations_path, params: { destination: { name: "alerts", webhook_url: URL } }
    end

    destination = Destination.find_by!(name: "alerts")
    assert_redirected_to new_connection_path(destination_id: destination), "the event that is here goes on into its message"
    assert_equal "Created alerts.", flash[:notice]
    assert_equal URL, destination.webhook_url
  end

  test "a second press leads on as the first one did, and makes and logs nothing" do
    { { destination: { name: "alerts", webhook_url: URL } } => ->(alerts) { new_connection_path(destination_id: alerts) },
      { kind: "http", destination: { name: "billing", url: "https://api.example.com/hooks", sign_in: "bearer", token: "a-secret" } } => ->(billing) { edit_destination_path(billing) } }.each do |params, next_page|
      post(destinations_path, params:)

      assert_no_difference [ -> { Destination.count }, -> { Change.count } ] do
        post(destinations_path, params:)
      end
      assert_redirected_to next_page.(Destination.last)
      assert_equal "Created #{Destination.last.name}.", flash[:notice]
    end
  end

  test "create leads to the wire without an event, to a first connection past the first run, and to the other destinations once there is one" do
    create = -> { post destinations_path, params: { destination: { name: "alerts", webhook_url: URL } } }

    connection = connect(sources(:github), "eng")
    create.call
    assert_redirected_to destinations_path

    Event.delete_all
    create.call
    assert_redirected_to root_path

    connection.destroy!
    Source.update_all(created_at: 91.days.ago)
    create.call
    assert_redirected_to new_connection_path(destination_id: Destination.find_by!(name: "alerts"))

    Source.find_each(&:delete_later)
    create.call
    assert_redirected_to root_path
  end

  test "update leads to the wire while it waits for a first message that did not arrive" do
    receive_event(sources(:github), { connect(sources(:github), "eng") => :failed })

    patch destination_path(@destination), params: { destination: { name: "releases", webhook_url: "" } }

    assert_redirected_to root_path
  end

  test "only the first destination has a name already, which is that of its kind, so a person starts with the next field" do
    get new_destination_path(kind: "discord")
    assert_select "#destination_name[autofocus]:not([value])"

    Destination.delete_all
    get new_destination_path(kind: "discord")
    assert_select "#destination_name[value=Discord][data-given=Discord]"
    assert_equal [ "destination[webhook_url]" ], css_select("[autofocus]").pluck("name")
  end

  test "another kind brings its fields alone, and takes no focus from the list of kinds" do
    get new_destination_path(kind: "http"), headers: { "Turbo-Frame" => "destination-setup" }

    assert_select "turbo-frame#destination-setup input[name=kind][value=http]"
    assert_select "turbo-frame#destination-setup label", "Endpoint URL"
    assert_select "turbo-frame #kind, turbo-frame #destination_name, turbo-frame [autofocus]", false
    assert_select "head [data-turbo-track]", { minimum: 1 }, "Without the same head, Turbo files the page under its old URL, and Back loses what was typed."

    get new_destination_path
    assert_select "#kind[form=destination-kind]"
    assert_select "form#destination-kind[method=get] [name]", false, "what a person types goes into no URL"
  end

  test "what a hint has no room for opens below it" do
    get new_destination_path(kind: "s3")

    assert_select "#destination_access_key_id_hint", "Of a user that may do s3:PutObject in this bucket."
    assert_select ".field .disclosure", /When it needs more permissions\s+When a flow sets its own keys, s3:GetObject too/
  end

  test "edit has the name of the destination as its title, with its kind and its last change, also after a refusal" do
    @destination.update!(name: "releases")

    [ -> { get edit_destination_path(@destination) }, -> { patch destination_path(@destination), params: { destination: { name: "" } } } ].each do |request|
      request.call

      assert_select "h1", "releases"
      assert_equal [ "Slack", "Renamed just now by one@example.com" ], css_select(".facts > span").map { it.text.squish }
      assert_equal [ "Save", "Delete" ], css_select("form.edit_destination button, main form .actions button").map { it.text.squish }.first(2)
    end
  end

  test "edit leads on to a connection until there is one" do
    get edit_destination_path(@destination)
    assert_select "a[href=?]", new_connection_path(destination_id: @destination), "Connect it"

    Connection.create!(source: sources(:github), destination: @destination, transform: sending("Hello"))
    get edit_destination_path(@destination)
    assert_select "a", text: "Connect it", count: 0
  end

  test "edit leads on to no connection while the destination is about to go, because the connection would be refused" do
    Connection.where(destination: @destination).delete_all
    @destination.delete_later
    get edit_destination_path(@destination)

    assert_select ".going", /is deleted in/
    assert_select "a", text: "Connect it", count: 0
  end

  test "create without a name and with the URL of another site" do
    assert_no_difference -> { Destination.count } do
      post destinations_path, params: { destination: { name: " ", webhook_url: "https://example.com/" } }
    end

    assert_response :unprocessable_content
    assert_select "#destination_name_error", "Name can't be blank"
    assert_select "#destination_webhook_url_error", "Webhook URL must start with https://hooks.slack.com/"
    assert_select "label", "Webhook URL"
  end

  test "the URL of a webhook comes with a link to where its service shows how to make one" do
    { "slack" => "https://docs.slack.dev/", "discord" => "https://support.discord.com/", "teams" => "https://support.microsoft.com/" }.each do |kind, site|
      get new_destination_path(kind:)

      assert_select "#destination_webhook_url_hint a[target=_blank][href^=?]", site, /\AHow to make a webhook in (Slack|Discord|Teams)\z/
    end
  end

  test "edit shows the name, and only that the URL is saved" do
    get edit_destination_path(@destination)

    assert_select "#destination_name[value=deploys]"
    assert_select "#destination_webhook_url:not([value]):not([required])[placeholder=?]", "Saved. Paste to replace it."
    assert_no_match @destination.webhook_url, response.body
  end

  test "a URL that postie refuses is not in the page either" do
    post destinations_path, params: { destination: { name: "alerts", webhook_url: "#{URL}?" } }

    assert_select "#destination_webhook_url[required]:not([value]):not([placeholder])"
    assert_no_match "secret", response.body
  end

  test "update without a new URL keeps the saved one" do
    patch destination_path(@destination), params: { destination: { name: "releases", webhook_url: "" } }

    assert_redirected_to destinations_path
    assert_equal [ "releases", "http://127.0.0.1:9/services/deploys" ], Destination.find(@destination.id).then { [ it.name, it.webhook_url ] }
  end

  test "each kind has a form with the fields of its setup" do
    {
      "discord" => [ "Name", "Webhook URL" ], "teams" => [ "Name", "Webhook URL" ], "google_chat" => [ "Name", "Webhook URL" ], "mattermost" => [ "Name", "Webhook URL" ],
      "telegram" => [ "Name", "Bot token", "Chat ID" ], "matrix" => [ "Name", "Homeserver URL", "Room ID", "Access token" ], "mail" => [ "Name", "To" ]
    }.each do |kind, labels|
      get new_destination_path(kind:)

      assert_equal [ "Where it sends", *labels ], css_select(".field-label").map(&:text), kind
      assert_select ".alert", false
    end
    assert_select "input[type=email]#destination_address[required]"
  end

  test "the form of a mail destination says when mail is off" do
    destination = Destination::Mail.create!(name: "team", address: "team@example.com")

    without_mail do
      [ new_destination_path(kind: "mail"), edit_destination_path(destination) ].each do |path|
        get path
        assert_select ".alert", /Mail is off\s+postie cannot send mail yet\. Whoever runs this server turns it on with SMTP_ADDRESS\./
      end
    end
  end

  test "a new endpoint leads to its signing secret, and to how the endpoint checks it" do
    assert_difference -> { Destination::Http.count } => 1 do
      post destinations_path, params: { kind: "http", destination: { name: "billing", url: "https://api.example.com/hooks", sign_in: "none", token: "left over" } }
    end

    destination = Destination::Http.find_by!(name: "billing")
    assert_redirected_to edit_destination_path(destination)
    assert_nil destination.token

    follow_redirect!
    assert_select "#destination_url[value=?]", "https://api.example.com/hooks"
    assert_select "code", destination.signing_secret
    assert_select "details", /How the endpoint checks a request/
  end

  test "edit says only that a credential is saved" do
    destination = Destination::Http.create!(name: "billing", url: "https://api.example.com/hooks", sign_in: "bearer", token: "a-secret")

    get edit_destination_path(destination)

    assert_select "fieldset:not([disabled]) #destination_token:not([value])[placeholder=?]", "Saved. Paste to replace it."
    assert_select "fieldset[disabled] #destination_password"
    assert_select "#destination_sign_in option[selected]", "Bearer token"
    assert_no_match "a-secret", response.body
  end

  # Many services take a key as the user, with any password.
  test "the user of an endpoint is never in a page, and can be kept, replaced and removed" do
    destination = Destination::Http.create!(name: "billing", url: "https://api.example.com/hooks", sign_in: "basic", user: "a-secret-key", password: "x")
    saved = -> { Destination.find(destination.id).then { [ it.user, it.password ] } }

    get edit_destination_path(destination)
    assert_select "#destination_user[type=password]:not([value]):not([required])[placeholder=?]", "Saved. Paste to replace it."
    assert_select "#destination_user_hint", "Hidden like a password, because some services take a key here."
    assert_no_match "a-secret-key", response.body

    patch destination_path(destination), params: { destination: { name: "invoices", sign_in: "basic", user: "", password: "" } }
    assert_redirected_to destinations_path
    assert_equal [ "a-secret-key", "x" ], saved.call

    patch destination_path(destination), params: { destination: { sign_in: "basic", user: "another:key", password: "" } }
    assert_response :unprocessable_content
    assert_select "#destination_user_error", "User must be one line without a colon"
    assert_no_match /a-secret-key|another:key/, response.body

    patch destination_path(destination), params: { destination: { sign_in: "basic", user: "another-key", password: "" } }
    assert_equal [ "another-key", "x" ], saved.call

    patch destination_path(destination), params: { destination: { sign_in: "none" } }
    assert_equal [ nil, nil ], saved.call
  end

  test "replacing the signing secret of an endpoint" do
    destination = Destination::Http.create!(name: "billing", url: "https://api.example.com/hooks")

    assert_changes -> { destination.reload.signing_secret } do
      patch destination_signing_secret_path(destination)
    end
    assert_redirected_to edit_destination_path(destination)
    assert_equal "Replaced the signing secret of billing.", flash[:notice]

    patch destination_signing_secret_path(@destination)
    assert_response :not_found
  end

  test "a kind that postie does not have is not found" do
    get new_destination_path(kind: "delivery")
    assert_response :not_found

    assert_no_difference -> { Destination.count } do
      post destinations_path, params: { kind: "Destination::Slack", destination: { name: "alerts", webhook_url: URL } }
    end
    assert_response :not_found
  end

  test "the form and the list draw a kind from its class alone" do
    pager = Class.new(Destination) do
      def self.title = "Pager"
      setup :number, as: :text, label: "Number", hint: "Where it rings."
      setup :mode, as: :select, label: "Mode", choices: { "quiet" => "Quiet", "loud" => "Loud" }
      setup :pin, as: :password, label: "PIN", secret: true, only: { mode: "loud" }
    end

    stub_const(Destination, :Pager, pager, exists: false) do
      stub_const(Destination, :KINDS, %w[ Slack Pager ]) { get new_destination_path(kind: "pager") }
    end

    assert_equal [ "Slack", "Pager" ], css_select("label:contains('Where it sends') + .select option").map(&:text)
    assert_select "#kind option[selected][value=pager]", "Pager"
    assert_select "input[name=kind][value=pager]"
    assert_select "label[for=destination_number]", "Number"
    assert_select "#destination_number_hint", "Where it rings."
    assert_select "#destination_mode option", 2
    assert_select "fieldset[disabled] input[type=password]#destination_pin"
  end

  test "update changes a destination" do
    patch destination_path(@destination), params: { destination: { name: "releases", webhook_url: URL } }

    assert_redirected_to destinations_path
    assert_equal "Updated releases.", flash[:notice]
    assert_equal [ "releases", URL ], Destination.find(@destination.id).then { [ it.name, it.webhook_url ] }
  end

  test "another place asks for the secret again, says why, and does not say that one is saved" do
    destination = Destination::Http.create!(name: "billing", url: "https://api.example.com/hooks", sign_in: "bearer", token: "a-secret")
    move = ->(**config) { patch destination_path(destination), params: { destination: { url: "https://other.example.com/hooks", sign_in: "bearer", token: "", **config } } }

    move.call
    assert_response :unprocessable_content
    assert_select "#destination_url[value=?]", "https://other.example.com/hooks"
    assert_select "#destination_token_error", "Token must be pasted again, because postie gives the saved one to no other place"
    assert_select "#destination_token:not([value]):not([placeholder])"
    assert_no_match "a-secret", response.body

    move.call(name: "", token: "another-secret")
    assert_select ".field-error", 1
    assert_select "#destination_token:not([value]):not([placeholder])"

    move.call(url: "https://api.example.com/v2", name: "")
    assert_select "#destination_token[placeholder=?]", "Saved. Paste to replace it."
    assert_equal [ "https://api.example.com/hooks", "a-secret" ], Destination.find(destination.id).then { [ it.url, it.token ] }

    move.call(token: "another-secret")
    assert_redirected_to destinations_path
    assert_equal [ "https://other.example.com/hooks", "another-secret" ], Destination.find(destination.id).then { [ it.url, it.token ] }
  end

  test "a new secret that comes with a mistake elsewhere is not saved, and the form says so" do
    post destinations_path, params: { destination: { name: "", webhook_url: URL } }
    assert_select "#destination_name[autofocus]"
    assert_select "#destination_webhook_url[required]:not([value])"
    assert_select "#destination_webhook_url_hint", /\ANothing was saved, so paste it again\./

    patch destination_path(@destination), params: { destination: { name: "", webhook_url: URL } }
    assert_select "#destination_webhook_url[required]:not([value]):not([placeholder^=Saved])"
    assert_select "#destination_webhook_url_hint", /\ANothing was saved, so paste it again\./

    patch destination_path(@destination), params: { destination: { name: "", webhook_url: "" } }
    assert_select "#destination_webhook_url[placeholder=?]:not([required])", "Saved. Paste to replace it."
    assert_no_match "Nothing was saved", response.body
  end

  test "the focus is on the name of a new destination, on nothing to edit, and after a refusal on the first field with a mistake" do
    get new_destination_path
    assert_equal [ "destination_name" ], css_select("[autofocus]").map { it["id"] }

    get edit_destination_path(@destination)
    assert_empty css_select("[autofocus]")

    patch destination_path(@destination), params: { destination: { name: "deploys", webhook_url: "https://example.com/" } }
    assert_equal [ "destination_webhook_url" ], css_select("[autofocus]").map { it["id"] }

    post destinations_path, params: { kind: "http", destination: { name: "billing", url: "nowhere", sign_in: "bearer", token: "" } }
    assert_equal [ "destination_url" ], css_select("[autofocus]").map { it["id"] }
  end

  test "update without a name" do
    patch destination_path(@destination), params: { destination: { name: "", webhook_url: URL } }

    assert_response :unprocessable_content
    assert_select "#destination_name_error", "Name can't be blank"
    assert_select "dialog", /Delete deploys\?/
    assert_not_equal URL, Destination.find(@destination.id).webhook_url
  end

  test "destroy deletes one destination" do
    alerts = Destination::Slack.create!(name: "alerts", webhook_url: URL)

    delete destination_path(@destination)

    assert_redirected_to destinations_path
    assert_equal "Deleting deploys.", flash[:notice]
    assert_equal 2, Destination.count

    travel 31.seconds
    perform_enqueued_jobs
    assert_equal [ alerts ], Destination.all
  end
end
