require "test_helper"
require "test_helpers/draft_test_helper"
require "test_helpers/endpoint_test_helper"
require "test_helpers/flow_parts_test_helper"

# The page of a connection asks for these, and each answer draws the parts of that page.
class Connections::DraftsControllerTest < ActionDispatch::IntegrationTest
  include DraftTestHelper
  include EndpointTestHelper
  include FlowPartsTestHelper

  setup do
    sign_in_as users(:one)
    steps = [ filter_step("s1", rule("body.ref", "is", "main")), send_step("s2", words("Pushed")) ]
    @connection = connect(destinations(:deploys), { "steps" => steps })
    @event = events(:push)
  end

  test "what a person types is kept, and the answer shows what comes of it" do
    message = [ words("New: "), field("body.ref") ]
    rules = { s1: { "0" => { pill: field("body.ref").to_json, check: "is not", words: "v1" } } }

    patch connection_draft_path(@connection), params: page(texts: { s2: message.to_json }, rules:)

    assert_equal [ "is not", "v1" ], flow.rules.sole.values_at("op", "right")
    assert_equal message, flow.text_of(flow.steps.last).parts
    assert_select ".output-message-body", "New: refs/heads/main"
    assert_select "#draft-state", /Not saved\. postie still sends what was saved/
    assert_equal "Pushed", @connection.reload.transform["steps"].last["fields"]["text"].sole["text"]
  end

  test "the text for each item of a list goes to its list" do
    message = [ each_of("body.commits", most: 10) ]
    lists = { e1: { text: [ field("body.commits.0.message") ].to_json, sep: ", ", most: "3" } }

    patch connection_draft_path(@connection), params: page(texts: { s2: message.to_json }, lists:)

    written = flow.text_of(flow.steps.last).lists.sole
    assert_equal [ [ field("message") ], ", ", 3 ], written.part.values_at("parts", "sep", "most")
  end

  test "a press adds a step, a case or a rule to all that stands on the page, and takes it away again" do
    rules = { s1: { "0" => { pill: field("body.ref").to_json, check: "is", words: "typed" } } }
    post connection_draft_steps_path(@connection, type: "route", place: "top", before: "s2"), params: page(rules:)
    assert_equal [ "typed", "route" ], [ flow.rules.first["right"], flow.steps.last["type"] ]

    post connection_draft_cases_path(@connection, route: "s3", path: "body.ref", value: "v1"), params: page
    added = flow.steps.last["cases"].sole
    assert_equal [ "v1", [ "v1" ] ], [ added["label"], added["rules"].pluck("right") ]

    post connection_draft_rules_path(@connection, owner: added["id"], path: "body.pusher.name"), params: page
    assert_equal "octocat", flow.find(added["id"])["rules"].last["right"]

    post connection_draft_rules_path(@connection, owner: added["id"], path: "body.ref"), params: page
    joined = flow.find(added["id"])["rules"].first
    assert_equal [ "is one of", [ "v1", "refs/heads/main" ] ], joined.values_at("op", "right")

    delete connection_draft_rule_path(@connection, "#{added["id"]}-0"), params: page
    assert_equal [ "body.pusher.name" ], flow.find(added["id"])["rules"].map { |rule| rule["value"]["path"] }

    delete connection_draft_case_path(@connection, added["id"]), params: page
    delete connection_draft_step_path(@connection, "s3"), params: page
    assert_equal %w[ s1 s2 ], flow.steps.pluck("id")
  end

  test "a menu shows the fields of the event, for a rule and for the items of a list" do
    @event.update!(body: { ref: "main", commits: [ { message: "Fix it" } ] }.to_json)

    get connection_draft_fields_path(@connection, owner: "s1"), headers: { "Turbo-Frame" => "menu" }
    assert_select "turbo-frame#menu .menu-item[formaction*='path=body.ref']", /ref\s*main/

    get connection_draft_fields_path(@connection, list: "body.commits"), headers: { "Turbo-Frame" => "menu" }
    assert_equal [ "message" ], css_select(".menu-item .mono").map(&:text)
  end

  test "the menu of a pill has each format with its result" do
    part = field("body.pusher.name").to_json

    get connection_draft_pill_path(@connection, part:, step: "s2", place: "text"), headers: { "Turbo-Frame" => "menu" }

    assert_select ".menu-item", /UPPER CASE\s*OCTOCAT/
  end

  test "the menu of a mention can only remove it" do
    part = { t: "token", token: "here" }.to_json

    get connection_draft_pill_path(@connection, part:, step: "s2", place: "text"), headers: { "Turbo-Frame" => "menu" }

    assert_select ".menu-head", "@here"
    assert_equal [ "Remove this field" ], css_select(".menu-item").map(&:text)
  end

  test "the menu of a Route has the values of a field that the recent events have" do
    sources(:github).events.create!(headers: {}, body: { ref: "v1" }.to_json, topic: "push")
    post connection_draft_steps_path(@connection, type: "route", place: "top", before: "s2"), params: page

    get new_connection_draft_case_path(@connection, route: "s3", path: "body.ref")

    assert_select ".menu-item", /ref is v1/
    assert_select ".menu-item", %r{ref is refs/heads/main}
  end

  test "a mention is a pill for an ID of the destination, and an error for anything else" do
    get connection_draft_mention_path(@connection, id: " U04MINAPRK ")
    assert_match "@U04MINAPRK", css_select("[data-pill-text-target=ready]").sole["data-pill"]

    get connection_draft_mention_path(@connection, id: "bob")
    assert_select ".field-error", "This is not a Slack ID. It starts with U, W or S, like U04MINAPRK."
  end

  test "a test sends the draft for real, and saves nothing" do
    endpoint = start_endpoint { [ 202, {}, [ "queued" ] ] }
    connection = connect(forward(url: endpoint.url), posting("Pushed"))

    send_test connection, "Tried"

    assert_select "[target=test-result]", /Test accepted.*The endpoint answered 202 Accepted\..*queued/m
    assert_equal "Tried", endpoint.requests.pop(true).body
    assert_equal posting("Pushed"), connection.reload.transform
  end

  test "a test lets other requests run while it waits, but not with a large event in memory" do
    connection = connect(forward(url: start_endpoint.url), posting("Pushed"))
    marks = 0
    env = { "puma.mark_as_io_bound" => -> { marks += 1 } }

    stub_const(Transform, :LARGE_EVENT, 1) { send_test connection, "Tried", env: }
    assert_equal 0, marks

    send_test(connection, "Tried", env:)
    assert_equal 1, marks
  end

  test "an earlier version comes into the draft, and the draft from before is one press away" do
    @connection.update!(transform: sending("Second"))

    mine = { s1: [ words("Mine") ].to_json }

    patch connection_draft_version_path(@connection, @connection.versions.last), params: page(texts: mine)
    assert_equal "Pushed", flow.text_of(flow.steps.last).parts.sole["text"]
    assert_select ".history-back button", "Back to your draft"

    post connection_draft_return_path(@connection), params: page
    assert_equal "Mine", flow.text_of(flow.steps.last).parts.sole["text"]

    other = connect(destinations(:deploys), sending("Other"))
    patch connection_draft_version_path(@connection, other.versions.sole), params: page
    assert_response :not_found
  end

  test "Discard draft brings back what postie sends now" do
    patch connection_draft_path(@connection), params: page(texts: { s2: [ words("Mine") ].to_json })

    delete connection_draft_path(@connection), params: page

    assert_empty Draft.all
    assert_select ".output-message-body", false
    assert_select "#draft-state", /Saved less than a minute ago by one@example\.com\./
  end

  test "a draft of a new connection begins with the first change, not with the page" do
    get new_connection_path(source_id: sources(:shop))
    assert_empty Draft.all

    form = css_select("#draft-form").sole["action"]
    patch form, params: { draft: { sender: "generic", texts: { s1: [ words("Paid") ].to_json } } }
    get new_connection_path

    assert_select "[aria-label='Message text']", "Paid"
    assert_select "#draft_source_id [selected]", "shop"
    assert_select "#draft-state", /shop to deploys\. postie sends nothing yet\./
  end

  test "a person who comes back to a draft from another source and another chat gets the fields of that source" do
    chat = Destination::Discord.create!(name: "ops", webhook_url: "https://discord.com/api/webhooks/1/a")
    form = { source_id: sources(:shop).id, destination_id: chat.id, kind: "discord", sender: "generic" }
    patch connection_draft_path("new"), params: { draft: { **form, texts: { s1: [ words("Half ") ].to_json } } }

    get new_connection_path(source_id: sources(:github), destination_id: destinations(:deploys))
    assert_equal sources(:shop), Draft.sole.source, "a page that a person only looks at changes nothing"
    get css_select("turbo-frame[src*='/fields']").first["src"], headers: { "Turbo-Frame" => "menu" }
    assert_select ".menu-item", /refs\/heads\/main/

    page = { **fields_of(Draft.sole), source_id: sources(:github).id, destination_id: destinations(:deploys).id }
    message = [ words("Half "), mention("here") ]
    patch connection_draft_path("new"), params: { draft: { **page, kind: "slack", texts: { s1: message.to_json } } }
    draft = Draft.sole
    assert_equal [ "slack", message ], [ draft.kind, draft.flow.text_of(draft.flow.steps.last).parts ]
  end

  test "a draft goes on when the event that a person looked at is gone" do
    @event.destroy!

    patch connection_draft_path(@connection), params: page(texts: { s2: [ words("Later") ].to_json })

    assert_response :success
    assert_equal [ words("Later") ], flow.text_of(flow.steps.last).parts
  end

  test "an open page says that its connection is deleted, also after Save, and leaves alone what a person wrote" do
    @connection.delete_later

    [ connection_draft_path(@connection), connection_path(@connection) ].each do |address|
      patch address, params: { draft: { began_from: "x" } }, as: :turbo_stream
      assert_response :not_found
      assert_select "turbo-stream", count: 2
      assert_select "[target=draft-words]", /This connection is deleted, so postie keeps nothing that you write here\./
    end

    assert @connection.last_change.undo
    patch connection_draft_path(@connection), params: page(texts: { s2: [ words("Later") ].to_json })
    assert_equal [ words("Later") ], flow.text_of(flow.steps.last).parts
  end

  test "each person sees only their own draft" do
    patch connection_draft_path(@connection), params: page(texts: { s2: [ words("Mine") ].to_json })
    sign_in_as users(:two)

    get edit_connection_path(@connection)

    assert_select "[aria-label='Message text']", "Pushed"
    assert_select "#draft-state", /Saved less than a minute ago by one@example\.com\./
  end

  private
    def connect(destination, transform)
      Connection.create!(source: sources(:github), destination:, transform:)
    end

    def page(**fields)
      { draft: { **fields_of(draft), event_id: @event.id, **fields } }
    end

    def draft
      Draft.of_connection(@connection.reload, users(:one))
    end

    def flow
      draft.flow
    end

    def send_test(connection, message, **)
      fields = fields_of(Draft.of_connection(connection.reload, users(:one)))
      texts = { s1: [ words(message) ].to_json }

      post(connection_draft_test_path(connection), params: { draft: { **fields, texts: } }, **)
    end
end
