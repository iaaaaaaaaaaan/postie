require "application_system_test_case"
require "test_helpers/design_audit"
require "test_helpers/tracker_test_helper"

# The kinds of destination that keep what an event becomes: issues, a queue and a bucket.
class RecordsTest < ApplicationSystemTestCase
  include DesignAudit
  include TrackerTestHelper

  KEY = { access_key_id: "AKIAIOSFODNN7EXAMPLE", secret_access_key: "secret/Access+key" }
  LONG = "<!here> @octocat #1 #{"fraudulent" * 12} https://example.com/#{"a" * 80}"

  teardown { stop_emulating }

  %w[ light dark ].product([ 320, 1440 ], [ false, true ]).each do |scheme, width, touch|
    label = "in #{scheme} at #{width}px#{" on a touchscreen" if touch}"

    test "the setup and the editor of an issue, a queue and a bucket #{label} meet the design criteria" do
      record({ dispute: "dp_1", reason: LONG, status: "won" }, { dispute: "dp_1", reason: LONG, status: "open" })
      github_issues name: "disputes" * 12
      Destination::Sqs.create!(name: "orders", queue_url: "#{start_endpoint.url}/123456789012/#{"orders" * 10}.fifo", **KEY)
      Destination::S3.create!(name: "archive", bucket_url: "#{start_endpoint.url}/acme-events", **KEY)
      emulate(scheme:, width:, touch:)
      sign_in_as users(:one)

      %w[ github_issues s3 ].each do |kind|
        visit new_destination_path(kind:)
        assert_field "Name"
        assert_design "new #{kind} destination #{label}", lacking: [ "scroll regions" ]
      end

      visit new_connection_path
      select "disputes" * 12, from: "Destination"
      select "github", from: "Source"
      add_field "body", "reason"
      add_field "labels", "reason"
      assert_design "issue editor #{label}", lacking: [ "scroll regions" ]
      show_pane "Output", width
      assert_text "This event opens an issue."
      assert_design "issue editor #{label}, Output", lacking: [ "scroll regions" ]

      %w[ orders archive ].zip([ "Deduplication ID", "Type" ]).each do |name, about|
        show_pane "Transform", width
        select name, from: "Destination"
        assert_selector ".flow-send", text: /queue|bucket/
        assert_design "#{name} editor #{label}", lacking: [ "scroll regions" ]
        show_pane "Output", width
        assert_selector ".output-request dt", text: about
        assert_design "#{name} editor #{label}, Output", lacking: [ "scroll regions" ]
      end
    end
  end

  test "a person sets GitHub Issues up, sees the issue before anything goes out, tests it, saves it, and later events go to that issue" do
    record({ dispute: "dp_1", reason: "<!here> @octocat", status: "needs_response" })
    sign_in_as users(:one)

    visit destinations_path
    click_on "New destination"
    click_on "GitHub Issues"
    assert_text "with the repository permission Issues set to Read and write"
    fill_in "Name", with: "disputes"
    fill_in "Repository", with: "billing"
    fill_in "GitHub token", with: GITHUB_TOKEN
    click_on "Create destination"
    assert_text "Repository must be owner/name, like acme/billing"
    fill_in "Repository", with: "acme/billing"
    fill_in "GitHub token", with: GITHUB_TOKEN
    click_on "Create destination"
    assert_text "Created disputes."

    visit new_connection_path
    select "disputes", from: "Destination"
    select "github", from: "Source"
    add_field "title", "dispute"
    add_field "body", "reason"
    add_field "labels", "status"
    add_field "same issue for", "dispute"
    assert_text "This event opens an issue for dp_1. Later events with this value comment on it."
    assert_selector ".output-tags", exact_text: "Open needs_response", normalize_ws: true
    assert_selector ".output-payload", text: "\\\\<!here> @\u2060octocat"
    assert_empty @tracker.requests

    click_on "Send test"
    assert_text "GitHub answered 201 Created. It opened issue #214."
    assert_text "This event comments on #214."
    assert_no_selector ".output-tags"
    click_on "Create connection"
    assert_text "github is connected to disputes"

    visit connections_path
    click_on "github to disputes"
    assert_text "This event comments on #214."
    assert_selector ".output-request-line", text: "/repos/acme/billing/issues/214/comments"

    perform_enqueued_jobs { record({ dispute: "dp_1", reason: "Evidence is due", status: "open" }) }
    assert_equal [ 1, 1 ], [ @github.issues.size, @github.comments.size ]
    @refuse = ->(_) { [ 403, {}, [ '{"message":"Resource not accessible by personal access token"}' ] ] }
    perform_enqueued_jobs { record({ dispute: "dp_1", reason: "Lost", status: "open" }) }
    visit event_path(Event.last)
    assert_text "The token cannot write issues in this repository. It needs the permission Issues: Read and write."
  end

  test "a flow moved between trackers keeps its fields, and a bucket says when a key cannot be" do
    record({ dispute: "dp_1", reason: "Paid back", status: "won" })
    github_issues name: "disputes"
    linear name: "eng"
    Destination::S3.create!(name: "archive", bucket_url: "#{start_endpoint.url}/acme-events", **KEY)
    sign_in_as users(:one)

    visit new_connection_path
    select "disputes", from: "Destination"
    select "github", from: "Source"
    add_field "title", "reason"
    add_field "same issue for", "dispute"
    assert_text "This event opens an issue for dp_1."
    select "eng", from: "Destination"
    assert_selector ".output-subject", exact_text: "Paid back"
    assert_text "This event opens an issue for dp_1."
    assert_selector ".output-payload", text: "(the ID of team ENG)"

    click_on "JavaScript"
    fill_in "JavaScript", with: "return { body: body.reason, key: body.dispute, state: body.status === 'won' ? 'closed' : '' }"
    assert_text "This event opens an issue for dp_1 and closes it, since there is none yet."
    assert_selector ".output-tags", exact_text: "Closed"

    select "archive", from: "Destination"
    fill_in "JavaScript", with: "return { body, key: body.reason }"
    assert_selector ".output-request dd", text: "Paid back"
    assert_selector ".output-body", text: '"dispute": "dp_1"'
    fill_in "JavaScript", with: "return { body, key: '../a' }"
    assert_text "A key has no . or .. between its slashes, and no control characters."
  end

  private
    def record(*bodies)
      bodies.each { |body| sources(:github).events.create!(headers: { "content-type" => "application/json" }, body: body.to_json) }
    end

    def add_field(part, path)
      click_on "Add a field to the #{part}"
      fill_in "Search fields", with: path
      find(".editor-menu-row", text: path, match: :first).click
    end

    def show_pane(name, width)
      find(".editor-tabs button", text: name).click if width < 900
    end
end
