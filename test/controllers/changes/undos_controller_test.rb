require "test_helper"

class Changes::UndosControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:one)
    @source = sources(:github)
  end

  test "what a person deletes leaves its list at once, and Undo in the notice brings it back with all that it had" do
    destination = destinations(:deploys)
    connection = Connection.create!(source: @source, destination:, transform: sending("A push"))
    @source.receive(@source.sample(@source.sender))

    { @source => sources_path, destination => destinations_path, connection => connections_path }.each do |thing, list|
      delete polymorphic_path(thing)
      follow_redirect!
      assert_equal list, path
      assert_select "main a", { text: thing.name, count: 0 }
      assert_select "#flash-notice .alert-title", "Deleted #{thing.name}."
      assert_select "#flash-notice .alert-body", "It works as before for 30 seconds, and then it is gone for good."

      post css_select("#flash-notice form").sole["action"], headers: { "Referer" => "http://www.example.com#{list}" }
      follow_redirect!
      assert_select "#flash-notice", /#{thing.name} stays, and lost nothing\./
      assert_select "main a", thing.name
    end

    travel 1.minute
    Deletable.finish_deletions
    assert_equal [ 1, 1 ], [ Connection.count, Delivery.count ]
  end

  test "the page of what is deleted leads to the log, which says who deleted it and has Undo for 30 seconds" do
    connection = Connection.create!(source: @source, destination: destinations(:deploys), transform: sending("A push"))
    pages = {
      @source => source_path(@source),
      connection => edit_connection_path(connection),
      destinations(:deploys) => edit_destination_path(destinations(:deploys))
    }

    pages.each do |thing, page|
      thing.delete_later
      get page
      assert_redirected_to changes_path(at: thing.change_place)
      follow_redirect!
      assert_select "#flash-info", "This #{thing.class.change_type} is deleted."
      assert_select ".change button[aria-label^='Undo: one@example.com deleted the #{thing.class.change_type}']"

      travel 31.seconds
      get changes_path(at: thing.change_place)
      assert_select ".change button", false
    end
  end

  test "an undo of a connection whose source is deleted too says what is missing" do
    connection = Connection.create!(source: @source, destination: destinations(:deploys), transform: sending("A push"))
    [ connection, @source ].each(&:delete_later)

    from = { "Referer" => "http://www.example.com#{edit_connection_path(connection)}" }
    post change_undo_path(connection.last_change), headers: from
    2.times { follow_redirect! }
    words = "Its source or its destination is deleted too. Undo that as well to keep github to deploys."
    assert_select "#flash-info", words

    post change_undo_path(@source.last_change)
    assert_includes Connection.staying, connection
  end

  test "a press on a page from before the deletion changes nothing, and leads to the log" do
    connection = Connection.create!(source: @source, destination: destinations(:deploys), transform: sending("A push"))
    @source.delete_later

    patch source_token_path(@source, keep: "none")
    assert_redirected_to changes_path(at: @source.change_place)
    follow_redirect!
    assert_select "#flash-info", "This source is deleted."

    post connection_pause_path(connection)
    assert_redirected_to changes_path(at: connection.change_place)
    follow_redirect!
    assert_select "#flash-info", "This connection is deleted."
    assert_equal [ @source.token, false ], [ @source.reload.token, connection.reload.paused? ]
  end

  test "a press on Undo that comes too late says so" do
    @source.delete_later
    travel 31.seconds
    from = { "Referer" => "http://www.example.com#{sources_path}" }

    2.times do
      post change_undo_path(@source.last_change), headers: from
      follow_redirect!
      assert_equal sources_path, path
      assert_select "#flash-alert", "It is too late. github is deleted."
      Deletable.finish_deletions
    end
    assert_not Source.exists?(@source.id)

    post change_undo_path(@source.last_change), headers: { "Referer" => "http://www.example.com#{source_path(@source)}" }
    2.times { follow_redirect! }
    assert_equal changes_path(at: @source.change_place), request.fullpath
    assert_equal [ "flash-alert" ], css_select("[id^=flash-]").pluck("id")
  end

  test "with SSO on, only the owner takes back a deactivation or a reactivation" do
    Current.set(actor: users(:one)) { users(:no_password).deactivate }
    sign_in_as users(:two)
    get changes_path
    assert_select ".change button", false
    assert_select ".changes-foot", /While SSO is on, only the owner deactivates or reactivates users\./

    post change_undo_path(Change.last)
    assert_redirected_to changes_path
    assert_equal "Only the owner deactivates or reactivates users while SSO is on.", flash[:alert]
    assert users(:no_password).reload.deactivated_at?

    sign_in_as users(:one)
    post change_undo_path(Change.last)
    assert_not users(:no_password).reload.deactivated_at?
  end
end
