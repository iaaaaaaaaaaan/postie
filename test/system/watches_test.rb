require "application_system_test_case"
require "test_helpers/design_audit"
require "test_helpers/endpoint_test_helper"

class WatchesTest < ApplicationSystemTestCase
  include DesignAudit, EndpointTestHelper

  setup do
    @deploys = [ { id: 2, title: "Deploy 2", url: "https://deploys.example.com/2" }, { id: 1, title: "Deploy 1" } ]
    @site = start_endpoint { |request| request.path == "/gone" ? [ 404, {}, [] ] : [ 200, {}, [ JSON.generate(data: { deploys: @deploys }) ] ] }
  end

  teardown { stop_emulating }

  %w[ light dark ].product([ 320, 1440 ], [ false, true ]).each do |scheme, width, touch|
    label = "in #{scheme} at #{width}px#{" on a touchscreen" if touch}"

    test "the screens of a watched URL #{label} meet the design criteria" do
      emulate(scheme:, width:, touch:)
      sign_in_as users(:one)
      assert_emulated(scheme:, width:, touch:)

      visit new_source_path
      click_on "Watch a URL"
      select "User and password", from: "Sign in"
      assert_field "Password"
      assert_design "new watch #{label}", lacking: [ "scroll regions" ]

      fill_in "Name", with: "Every deploy of the shop and of its warehouse " * 3
      fill_in "URL", with: "#{@site.url}/#{"long-path-" * 12}"
      select "No sign-in", from: "Sign in"
      click_on "See what is there"
      assert_text "There is one at data.deploys."
      assert_design "new watch #{label}, with a URL that cannot be read", lacking: [ "scroll regions" ]

      fill_in "Path to the items", with: "data.deploys"
      click_on "Look again"
      assert_text "postie found 2 items."
      assert_design "new watch #{label}, with what postie found", lacking: [ "scroll regions" ]

      click_on "Watch it"
      assert_text "Found 2 items. postie will send only new ones."
      find("summary", text: "What postie asks").click
      assert_design "watched source #{label}", lacking: [ "controls", "scroll regions" ]

      Watch.sole.change(url: "#{@site.url}/gone")
      click_on "Check now"
      assert_text "postie cannot read this URL."
      assert_design "watched source #{label}, that cannot be read", lacking: [ "controls", "scroll regions" ]

      visit root_path
      assert_selector ".wire-note", text: "postie cannot read the URL of"
      assert_design "wire #{label}, with a watched URL that cannot be read", lacking: [ "scroll regions" ]

      Event.delete_all
      visit root_path(source_id: Watch.sole.source_id)
      assert_text "The next new item shows up here"
      assert_design "wire #{label}, before the first item", lacking: [ "controls", "scroll regions" ]
    end
  end

  test "a person sees what is at a URL before they watch it, and a new item becomes an event" do
    sign_in_as users(:one)
    visit new_watch_path
    fill_in "Name", with: "Deploys"
    fill_in "URL", with: @site.url
    assert_no_button "Watch it"
    assert_text "You can save after you have seen what is there."
    click_on "See what is there"
    assert_button "Watch it anyway"
    assert_no_text "You can save after"
    fill_in "Path to the items", with: "data.deploys"
    assert_no_button "Watch it anyway"
    assert_text "You can save after you have seen what is there."
    click_on "Look again"
    assert_text "Deploy 1"

    fill_in "URL", with: "#{@site.url}/deploys"
    assert_no_text "Deploy 1"
    assert_no_button "Watch it"
    click_on "Look again"
    click_on "Watch it"
    assert_text "Added by one@example.com"

    refresh
    buttons = -> { [ "Check now", "Edit", "Delete" ].map { find(:link_or_button, it).native.location.y } }
    assert_no_changes buttons do
      @deploys.unshift({ id: 3, title: "Deploy 3" })
      click_on "Check now"
      assert_selector ".alert", text: "1 new item became an event."
      assert_text "Deploy 3"
    end

    refresh
    assert_text "200 OK"
    assert_selector "dd", text: "data.deploys"
    assert_equal "#{@site.url}/deploys", find(".code-block code", match: :first).text
  end

  test "a person changes the URL of a source, and nothing that was there comes again" do
    watch = Watch.for_new_source(name: "Deploys", url: @site.url, items_path: "data.deploys", sign_in: "bearer", token: "t0ken").tap(&:save!)
    Watch.look_at(watch.id)
    sign_in_as users(:one)
    visit source_path(watch.source)

    click_on "Edit"
    fill_in "Minutes between checks", with: "60"
    assert_button "Save"
    fill_in "URL", with: "#{@site.url}/deploys"
    assert_no_button "Save"
    click_on "See what is there"
    assert_text "When you save, postie only notes what is there at that moment."
    click_on "Save"

    assert_text "Watched URL changed by one@example.com"
    assert_text "every 60 minutes"
    assert_equal [ "Bearer t0ken" ], Array.new(@site.requests.size) { @site.requests.pop.headers["authorization"] }.uniq
    assert_empty watch.source.events
  end

  test "a preview that arrives after a change is not shown" do
    gate = Queue.new
    slow = start_endpoint { gate.pop && [ 200, {}, [ "[]" ] ] }
    sign_in_as users(:one)
    visit new_watch_path
    fill_in "Name", with: "Deploys"
    fill_in "URL", with: slow.url
    click_on "See what is there"
    assert_button "Looking…", disabled: true
    fill_in "URL", with: "#{slow.url}/others"
    gate << true

    assert_button "Look again"
    assert_no_button "Watch it"
    assert_no_text "postie found"
  ensure
    gate.close
  end

  test "the editor of a connection says how to get an event of a watched URL" do
    watch = Watch.for_new_source(name: "Deploys", url: @site.url, items_path: "data.deploys").tap(&:save!)
    destination = Destination::Slack.create!(name: "deploys", webhook_url: "https://hooks.slack.com/services/T0/B0/a")
    connection = Connection.create!(source: watch.source, destination:, transform: sending("Hello"))
    sign_in_as users(:one)

    visit edit_connection_path(connection)
    assert_text "postie watches a URL for Deploys."
    assert_selector ".flow-node", text: "On new item"
    assert_no_text "On webhook"

    watch.send_newest
    visit edit_connection_path(connection)
    assert_selector ".editor-event", text: "Deploy 2"
  end
end
