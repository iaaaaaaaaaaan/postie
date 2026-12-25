require "test_helper"

class Changes::UndosControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:one)
    @source = sources(:github)
  end

  test "a press takes a change back, and the next page still says so" do
    patch source_path(@source), params: { source: { name: "GitHub main" } }
    made = Change.last

    post change_undo_path(made), headers: { "Referer" => changes_url(at: "source") }
    assert_redirected_to changes_url(at: "source")
    assert_equal "github", @source.reload.name

    follow_redirect!
    assert_select ".alert", /Undid “Renamed by one@example\.com” on GitHub main\./
    assert_equal [ "one@example.com undid “Renamed by one@example.com” on github now", "one@example.com renamed GitHub main now" ], css_select(".change-words > p:first-child").map { it.text.squish }
    assert_equal [ "No undo: Make the change again instead.", "Undone by one@example.com now" ], css_select(".change p.note").map { it.text.squish }
    assert_select ".change button", false
  end

  test "after a take-back, the pages of what it was about say so, and nothing says any more that it goes" do
    destination = destinations(:deploys)
    connection = Connection.create!(source: @source, destination:, transform: sending("A push"))
    delete destination_path(destination)
    post change_undo_path(Change.last)

    { source_path(@source) => "Last change just now by one@example.com", edit_destination_path(destination) => "“Deleted by one@example.com” undone by one@example.com now" }.each do |page, words|
      get page
      assert_equal [ words ], css_select(".facts-aside a, .last-change").map { it.text.squish }, page
    end

    [ connections_path, destinations_path, edit_connection_path(connection) ].each do |page|
      get page
      assert_select ".going, .last-change", false, page
    end
  end

  test "a second press and a press that comes too late change nothing, and say why" do
    @source.update!(name: "GitHub main")
    made = Change.last
    2.times { post change_undo_path(made) }

    assert_redirected_to changes_path
    assert_equal "It is undone already.", flash[:alert]

    @source.reload.update!(name: "a")
    made = Change.last
    @source.update!(name: "b")
    assert_no_difference(-> { Change.count }) { post change_undo_path(made) }
    assert_equal "It changed again since.", flash[:alert]
    assert_equal "b", @source.reload.name
  end

  test "what is about to go cannot be deleted again until a press takes that back" do
    destination = destinations(:deploys)
    connection = Connection.create!(source: @source, destination:, transform: sending("A push"))

    { @source => source_path(@source), destination => edit_destination_path(destination), connection => edit_connection_path(connection) }.each do |thing, page|
      get page
      assert_select "button[data-action='dialog#open']:not([disabled])", "Delete"

      thing.delete_later
      get page
      assert_select "button[data-action='dialog#open'][disabled][title='It is about to be deleted']", "Delete"

      post change_undo_path(Change.last)
      get page
      assert_select "button[data-action='dialog#open']:not([disabled])", "Delete"
    end
  end

  test "a deletion is on the page of its kind until it happens, and a press takes it back" do
    destination = destinations(:deploys)
    Connection.create!(source: @source, destination:, transform: sending("A push"))
    @source.receive(@source.sample(@source.sender))

    { source_path(@source) => [ sources_path, "github is deleted in 30 s, with 1 connection and 2 events. Until then it works as before." ],
      destination_path(destination) => [ destinations_path, "deploys is deleted in 30 s, with 1 connection and 1 delivery. Until then it works as before." ],
      connection_path(Connection.last) => [ connections_path, "github to deploys is deleted in 30 s, with 1 delivery. Until then it works as before." ] }.each do |path, (index, words)|
      events(:push).update_columns(source_id: @source.id)
      freeze_time { delete path and follow_redirect! }

      assert_equal index, request.path
      assert_equal words, css_select(".going p").map { it.text.squish }.join(" ")
      assert_select ".going [data-controller=countdown][data-countdown-seconds-value='30']", "in 30 s"
      post css_select(".going form").sole["action"], headers: { "Referer" => "http://www.example.com#{index}" }
      follow_redirect!
      assert_select ".alert", /stays, and lost nothing\./
      assert_select ".going", false
    end

    travel 1.minute
    perform_enqueued_jobs only: DeletionJob
    assert_equal [ 1, 1 ], [ Connection.count, Delivery.count ]
  end

  test "everything that goes with a source says so, and counts down" do
    connection = Connection.create!(source: @source, destination: destinations(:deploys), transform: sending("A push"))
    get edit_connection_path(connection)
    assert_select "turbo-frame#newest-change"
    assert_select "turbo-frame#newest-change *", false

    freeze_time do
      @source.delete_later
      words = "github is deleted in 30 s, with 1 connection and 1 event."

      { source_path(@source) => words, edit_source_path(@source) => words, edit_connection_path(connection) => words }.each do |page, expected|
        get page
        assert_select "turbo-frame#newest-change .going" do
          assert_select ".alert-title", expected
          assert_select "button[aria-label='Undo: one@example.com deleted the source github']"
        end
      end

      { connections_path => [ "github is deleted in 30 s by one@example.com, and this with it" ], destinations_path => [] }.each do |page, expected|
        get page
        assert_equal expected, css_select(".last-change").map { it.text.squish }
      end

      get changes_path
      assert_select "p.note", "It is still there, and goes in 30 s."
      assert_select "p.note [data-controller=countdown]"
    end
  end

  test "a watched URL that goes says so on its page and in its form" do
    watch = Watch.for_new_source(name: "Releases", url: "https://status.example.com/feed.xml").tap(&:save!)
    watch.source.delete_later

    [ source_path(watch.source), edit_watch_path(watch) ].each do |page|
      get page
      assert_select "turbo-frame#newest-change .going .alert-title", /\AReleases is deleted in \d+ s\.\z/
    end
  end

  test "a press that comes after the end says so where the log has it" do
    @source.delete_later
    deletion = Change.last
    travel 1.minute
    perform_enqueued_jobs only: DeletionJob

    post change_undo_path(deletion), headers: { "Referer" => "http://www.example.com#{source_path(@source)}" }
    2.times { follow_redirect! }
    assert_equal changes_path(at: @source.change_place), request.fullpath
    assert_select ".alert", "Its events and connections went with it."
  end

  test "a person cannot undo what they could not do on the page" do
    Current.set(actor: users(:one)) { users(:two).tap(&:deactivate).reactivate }
    sign_in_as users(:two)
    without_sso { get changes_path }
    assert_select "p.note", /No undo: You cannot deactivate yourself\./

    without_sso { post change_undo_path(Change.last) }
    assert_equal "You cannot deactivate yourself.", flash[:alert]
    assert_not users(:two).reload.deactivated_at?
  end

  test "with SSO on, only the owner takes back a deactivation or a reactivation" do
    Current.set(actor: users(:one)) { users(:no_password).deactivate }
    sign_in_as users(:two)
    get changes_path
    assert_select "p.note", /No undo: Only the owner deactivates or reactivates users while SSO is on\./

    post change_undo_path(Change.last)
    assert_equal "Only the owner deactivates or reactivates users while SSO is on.", flash[:alert]
    assert users(:no_password).reload.deactivated_at?

    sign_in_as users(:one)
    post change_undo_path(Change.last)
    assert_not users(:no_password).reload.deactivated_at?
  end

  test "a change that the log no longer has" do
    post change_undo_path(0)
    assert_response :not_found
  end
end
