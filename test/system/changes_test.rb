require "application_system_test_case"
require "test_helpers/delivery_test_helper"
require "test_helpers/design_audit"

class ChangesTest < ApplicationSystemTestCase
  include DeliveryTestHelper, DesignAudit

  LONG_NAME = "billing" * 20
  COUNTDOWN = /in \d+ s\b|any moment now/

  teardown { stop_emulating }

  [ 320, 1440 ].each do |width|
    label = "at #{width}px"

    test "the changes #{label} meet the design criteria" do
      emulate(scheme: "light", width:, touch: true)
      sign_in_as users(:one)
      Change.delete_all

      visit changes_path
      assert_selector "h1", text: "No change yet"
      assert_design "changes #{label}, empty", lacking: [ "controls", "scroll regions" ]

      source, destination = sources(:github), Destination::Http.create!(name: "orders", url: "https://api.example.com/orders")
      connection = Connection.create!(source:, destination:, transform: { "mode" => "javascript", "code" => "return {}" })
      source.update!(name: LONG_NAME)
      destination.update!(url: "https://api.example.com/#{"orders/" * 30}", sign_in: "bearer", token: "a-token")
      users(:two).deactivate
      Change::Undo.new(Change.last, by: users(:one)).run
      connection.destroy!
      Connection.create!(source:, destination: destinations(:deploys), transform: sending("Hello"))
      source.delete_later

      visit changes_path
      assert_selector ".change", count: 9
      assert_design "changes #{label}", lacking: [ "scroll regions" ]

      { sources_path => ".going", connections_path => ".last-change", destinations_path => ".list-item", users_path => ".list-item" }.each do |path, row|
        visit path
        assert_selector row
        assert_design "#{path} #{label}, with what is about to go", lacking: [ "controls", "scroll regions" ]
      end
    end
  end

  test "a person finds out who changed a source, and takes it back" do
    Current.set(actor: users(:two)) { sources(:github).update!(name: "GitHub main") }
    destinations(:deploys).update!(name: "releases")
    sign_in_as users(:one)

    click_on "Sources"
    assert_selector "h1", text: "Sources"
    click_on "GitHub main"
    find("a", text: /\ARenamed .+ by two@example\.com\z/).click
    assert_selector "h1", text: "Changes"
    assert_equal "GitHub main", find("#at").find("option:checked").text
    assert_selector ".change", count: 1

    find("#at").select "Anywhere"
    assert_selector ".change", count: 2
    assert_equal "at", page.evaluate_script("document.activeElement.id")
    find("#by").select "two@example.com"
    assert_selector ".change", count: 1
    find("button[aria-label='Undo: two@example.com renamed GitHub main']").click
    assert_selector ".change", text: "two@example.com renamed GitHub main\nUndone"

    refresh
    assert_selector ".change", text: "Undone"
    click_on "Sources"
    assert_link "github"
    assert_no_link "GitHub main"
  end

  test "every open page of what is about to go counts down, also when postie is late, and ends where the log says that it went" do
    source, destination = sources(:github), destinations(:deploys)
    connection = Connection.create!(source:, destination:, transform: sending("A push"))
    sign_in_as users(:one)
    pages = [ sources_path, connections_path, source_path(source), edit_source_path(source), edit_connection_path(connection), changes_path ]

    visit source_path(source)
    click_on "Delete"
    click_on "Delete source"
    assert_current_path sources_path
    left = find(".going [data-controller=countdown]", text: /\Ain \d+ s\z/).text
    assert_no_selector ".going", text: left

    windows = pages.index_with { |path| open_new_window.tap { |window| within_window(window) { visit path } } }
    windows.each_value { |window| within_window(window) { assert_text COUNTDOWN, wait: 5 } }

    within_window windows[edit_source_path(source)] do
      fill_in "Name", with: "typed while it counts down"
      Change.last.update_columns(deletes_at: Time.current)
      assert_text "github is deleted any moment now"
      wait_until_it_asks_twice
      assert_text "github is deleted any moment now"
      assert_field "Name", with: "typed while it counts down"
    end

    height = -> { page.evaluate_script("document.querySelector('.changes').getBoundingClientRect().height") }
    before = within_window(windows[changes_path], &height)
    Change.finish_deletions
    perform_enqueued_jobs only: DeletionJob
    windows.each do |path, window|
      within_window window do
        across_a_swap do
          assert_no_text COUNTDOWN, wait: 10
          assert_text({ sources_path => "shop", connections_path => "Connect a source to a destination" }.fetch(path, "Went with it github to deploys"))
        end
        assert_equal before, height.call, "The Undo of the next line does not come up under the pointer." if path == changes_path
      end
    end
  end

  test "an open page forgets a deletion that somebody else takes back, gives Delete back, and keeps what a person types" do
    sign_in_as users(:one)
    destinations(:deploys).delete_later
    visit edit_destination_path(destinations(:deploys))
    assert_text "deploys is deleted in"
    assert_button "Delete", disabled: true
    fill_in "Name", with: "releases"

    Change::Undo.new(Change.last, by: users(:two)).run
    assert_no_text "deploys is deleted", wait: 3
    click_on "Delete"
    within("dialog[open]", text: "Delete deploys?") { click_on "Cancel" }
    assert_field "Name", with: "releases"
    click_on "Save"
    click_on "releases"
    assert_text(/Renamed .+ by one@example\.com/)
  end

  test "a page whose countdown is over leaves a person alone who is on the way to another one" do
    sign_in_as users(:one)
    destinations(:deploys).delete_later
    visit destinations_path
    assert_text COUNTDOWN

    as_starts "process_action.action_controller", ->(payload) { sleep 2.5 if payload[:controller] == "UsersController" } do
      click_on "Users"
      Change::Undo.new(Change.last, by: users(:two)).run
      assert_selector "h1", text: "Users", wait: 10
    end
  end

  test "a page that comes back says what is true now, not what it said when it went, and sees by itself when the thing goes" do
    sign_in_as users(:one)
    destinations(:deploys).delete_later
    visit destinations_path
    assert_text "deploys is deleted in"

    click_on "Changes"
    assert_selector "h1", text: "Changes"
    Change.last.update_columns(deletes_at: 100.seconds.from_now)
    go_back
    assert_selector ".going", text: /deploys is deleted in (9\d|100) s/, wait: 2

    Change.last.update_columns(deletes_at: 1.second.ago)
    Change.last.finish_deletion
    assert_no_text "deploys", wait: 3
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

    # What a page asks postie, each second, is how long the deletion has.
    def wait_until_it_asks_twice
      execute_script <<~JS
        const { fetch } = window
        let asked = 0
        window.fetch = (...request) => {
          if (++asked === 2) document.title = "Asked twice"
          return fetch(...request)
        }
      JS
      assert_title "Asked twice", wait: 5
    end
end
