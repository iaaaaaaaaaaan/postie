require "application_system_test_case"
require "test_helpers/delivery_test_helper"
require "test_helpers/design_audit"

class ChangesTest < ApplicationSystemTestCase
  include DeliveryTestHelper, DesignAudit

  LONG_NAME = "billing" * 20
  COUNTDOWN = /in \d+ s\b|any moment now/

  teardown { stop_emulating }

  %w[ light dark ].product([ 320, 1440 ], [ false, true ]).each do |scheme, width, touch|
    label = "in #{scheme} at #{width}px#{" on a touchscreen" if touch}"

    test "the changes #{label} meet the design criteria" do
      emulate(scheme:, width:, touch:)
      sign_in_as users(:one)
      Change.delete_all

      visit changes_path
      assert_emulated(scheme:, width:, touch:)
      assert_text "No change yet."
      assert_design "changes #{label}, empty", lacking: [ "scroll regions" ]

      source, destination = sources(:github), Destination::Http.create!(name: "orders", url: "https://api.example.com/orders")
      connection = Connection.create!(source:, destination:, transform: { "mode" => "javascript", "code" => "return {}" })
      source.update!(name: LONG_NAME)
      destination.update!(url: "https://api.example.com/#{"orders/" * 30}", sign_in: "bearer", token: "a-token")
      users(:two).deactivate
      Change::Undo.new(Change.last, by: users(:one)).run
      connection.destroy!
      source.delete_later

      visit changes_path
      assert_selector ".change", count: 8
      assert_design "changes #{label}", lacking: [ "scroll regions" ]

      { sources_path => ".going", destinations_path => ".last-change", users_path => ".last-change" }.each do |path, newest|
        visit path
        assert_selector newest
        assert_design "#{path} #{label}, with the newest change", lacking: [ "controls", "scroll regions" ]
      end
    end
  end

  test "a person finds out who changed a source, and takes it back" do
    Current.set(actor: users(:two)) { sources(:github).update!(name: "GitHub main") }
    destinations(:deploys).update!(name: "releases")
    sign_in_as users(:one)

    click_on "Sources"
    click_on "Renamed by two@example.com"
    assert_selector "h1", text: "Changes"
    assert_equal "GitHub main", find_field("Where").find("option:checked").text
    assert_selector ".change", count: 1

    select "Anywhere", from: "Where"
    assert_selector ".change", count: 2
    assert_equal "Where", page.evaluate_script("document.activeElement.labels[0].textContent")
    select "two@example.com", from: "Who"
    assert_selector ".change", count: 1
    assert_selector "button[aria-label='Undo: two@example.com renamed GitHub main']"
    click_on "Undo"
    assert_text "Undid “Renamed by two@example.com” on GitHub main."
    assert_text "Undone by one@example.com"

    refresh
    assert_text "Undone by one@example.com"
    click_on "Sources"
    assert_link "github"
    assert_no_link "GitHub main"
  end

  test "every open page of what is about to go counts down, and ends where the log says that it went" do
    source, destination = sources(:github), destinations(:deploys)
    connection = Connection.create!(source:, destination:, transform: sending("A push"))
    sign_in_as users(:one)
    pages = [ source_path(source), edit_source_path(source), edit_connection_path(connection), changes_path, connections_path ]

    stub_const(Deletable, :TIME_TO_TAKE_BACK, 12.seconds) { source.delete_later }
    windows = pages.to_h { |path| [ path, open_new_window.tap { |window| within_window(window) { visit path } } ] }
    windows.each do |path, window|
      within_window(window) { assert_text COUNTDOWN, wait: 5 }
    end

    within_window windows[edit_source_path(source)] do
      assert_text "github is deleted any moment now", wait: 15
      fill_in "Name", with: "typed while postie is late"
      sleep 6 # the page asks again meanwhile
      assert_field "Name", with: "typed while postie is late"
      assert_text "github is deleted any moment now"
    end

    Change.finish_deletions
    perform_enqueued_jobs only: DeletionJob
    windows.each do |path, window|
      within_window window do
        across_a_swap do
          assert_no_text COUNTDOWN, wait: 10
          assert_text path == connections_path ? "No connections yet" : "No undo: Its events and connections went with it."
        end
      end
    end
  end

  test "an open page forgets a deletion that somebody else takes back, and keeps what a person types" do
    source = sources(:github)
    sign_in_as users(:one)
    stub_const(Deletable, :TIME_TO_TAKE_BACK, 6.seconds) { source.delete_later }
    visit edit_source_path(source)
    assert_text "github is deleted in"
    fill_in "Name", with: "GitHub main"

    Change::Undo.new(Change.last, by: users(:two)).run
    assert_no_text "github is deleted", wait: 12
    assert_equal "none", evaluate_script("getComputedStyle(document.getElementById('newest-change')).display"), "the empty frame takes no room"
    assert_field "Name", with: "GitHub main"
    click_on "Save"
    assert_text "Saved GitHub main."
  end

  test "an open page says at once that somebody else took a deletion back, and gives Delete back" do
    destination = destinations(:deploys)
    sign_in_as users(:one)
    destination.delete_later
    windows = [ destinations_path, edit_destination_path(destination) ].to_h { |path| [ path, open_new_window.tap { |window| within_window(window) { visit path } } ] }
    windows.each_value { |window| within_window(window) { assert_text "deploys is deleted in" } }

    Change::Undo.new(Change.last, by: users(:two)).run
    windows.each do |path, window|
      within_window window do
        assert_no_text "deploys is deleted", wait: 3
      end
    end

    within_window windows[edit_destination_path(destination)] do
      assert_no_selector "[title='It is about to be deleted']"
      click_on "Delete"
      assert_selector "dialog[open]", text: "Delete deploys?"
    end
  end

  test "a page that comes back says what is true now, not what it said when it went" do
    destination = destinations(:deploys)
    sign_in_as users(:one)
    destination.delete_later
    visit destinations_path
    assert_text "deploys is deleted in"

    click_on "Changes"
    assert_selector "h1", text: "Changes"
    sleep 6
    go_back
    assert_selector ".going", text: /deploys is deleted in (1\d|2[0-4]) s/, wait: 2
  end

  test "a page that comes back after the thing went says so" do
    sign_in_as users(:one)
    destinations(:deploys).delete_later
    visit destinations_path
    assert_text "deploys is deleted in"

    click_on "Changes"
    assert_selector "h1", text: "Changes"
    end_now Change.last
    go_back
    assert_no_text "deploys", wait: 3
  end

  test "a page that comes back sees by itself when the thing goes" do
    sign_in_as users(:one)
    destinations(:deploys).delete_later
    visit destinations_path
    assert_text "deploys is deleted in"

    click_on "Changes"
    assert_selector "h1", text: "Changes"
    go_back
    assert_text "deploys is deleted in"
    end_now Change.last
    assert_no_text "deploys", wait: 3
  end

  test "a page that waits for a deletion past its time sees at once when postie has done it" do
    stub_const(Deletable, :TIME_TO_TAKE_BACK, 3.seconds) do
      sign_in_as users(:one)
      destinations(:deploys).delete_later
      visit destinations_path
      assert_text "deploys is deleted any moment now", wait: 6
      sleep 1.5 # postie has said at least once that the time is up

      end_now Change.last
      assert_no_text "deploys", wait: 2.5
    end
  end

  test "where a field is gone, a message that is about to go counts down, and is back or gone with its end" do
    receive_event(sources(:github))
    connection = connect(sources(:github), "alerts")
    connection.lost_fields.create!(path: "body.number", read_as: [ "text" ], topics: [ "push" ], since: 3.hours.ago, last_had_id: 1, last_event_id: 1)
    sign_in_as users(:one)
    assert_selector ".wire-readers li", text: "Open the message"
    page.execute_script "window.firstDocument = true"

    connection.destination.delete_later
    assert_selector ".wire-readers li", text: /alerts is deleted in \d+ s, with 1 connection\./, wait: 10
    assert_no_selector ".wire-readers a"

    Change::Undo.new(Change.last, by: users(:two)).run
    assert_selector ".wire-readers li", text: "Open the message", wait: 3

    connection.destination.delete_later
    assert_selector ".wire-readers li", text: "alerts is deleted in", wait: 10
    end_now Change.last
    assert_no_selector ".wire-readers", wait: 3
    assert page.evaluate_script("window.firstDocument")
  end

  test "a countdown that postie no longer answers reads its page again after its time" do
    stub_const(Deletable, :TIME_TO_TAKE_BACK, 3.seconds) do
      sign_in_as users(:one)
      destinations(:deploys).delete_later
      visit destinations_path
      assert_text "deploys is deleted in"

      Session.delete_all
      assert_button "Sign in with SSO", wait: 10
    end
  end

  test "a list counts down to a deletion, and shows that it happened, also when postie is late" do
    stub_const(Deletable, :TIME_TO_TAKE_BACK, 8.seconds) do
      sign_in_as users(:one)
      visit source_path(sources(:shop))
      click_on "Delete"
      click_on "Delete source"

      left = find(".going [data-controller=countdown]", text: /\Ain \d s\z/).text
      assert_no_selector ".going", text: left
      assert_text "shop is deleted any moment now.", wait: 15
      sleep 6 # the page asks again meanwhile
      assert_text "shop is deleted any moment now."

      Change.finish_deletions
      perform_enqueued_jobs only: DeletionJob
      assert_no_text "shop", wait: 10
      assert_selector "h1", text: "Sources"
    end
  end

  private
    # Chromedriver loses the page when Turbo swaps it between two of its calls, and Capybara tries again only for a stale
    # element.
    def across_a_swap(tries: 3)
      yield
    rescue Selenium::WebDriver::Error::UnknownError => error
      raise unless error.message.include?("does not belong to the document") && (tries -= 1).positive?

      retry
    end

    def end_now(deletion)
      deletion.update_columns(deletes_at: 1.second.ago)
      deletion.finish_deletion
    end
end
