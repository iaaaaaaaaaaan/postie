require "test_helper"
require "test_helpers/delivery_test_helper"

class ProjectsControllerTest < ActionDispatch::IntegrationTest
  include DeliveryTestHelper

  setup do
    @owner = users(:one)
    sign_in_as @owner
  end

  test "with one project, only the account of the owner says the word" do
    get account_path
    assert_select ".panel", /Projects\s+Everybody here sees everything/
    assert_select ".panel a[href=?]", new_project_path, "New project"

    get new_project_path
    assert_select ".field-hint", /It starts empty.*stays in the project Main\./

    [ wire_path, sources_path, users_path, "/nowhere" ].each do |path|
      get path
      assert_equal [ "Postie" ], css_select(".shell-top").map { |top| top.text.squish }
      assert_no_match(/project/i, css_select("main").text)
    end

    sign_in_as users(:two)
    get account_path
    assert_no_match(/project/i, css_select("body").text)
  end

  test "the owner makes a second project, is its first user, and starts there as in a new postie" do
    post projects_path, params: { project: { name: "Payments" } }

    payments = Project.find_by!(name: "Payments")
    assert_equal [ [ @owner, true ] ], payments.memberships.map { |membership| [ membership.user, membership.admin ] }
    assert_redirected_to wire_path(payments)
    follow_redirect!
    assert_select "h1", "What should postie listen to?"
    assert_select "[id^=flash-]", false, "the name says it, and a notice would move the scene"
    assert_select ".shell-project-name", "Payments"
    assert_select "title", "The wire · Payments · Postie"
    assert_equal "one@example.com added the project Payments", Change.where(project_id: nil).last.sentence
  end

  test "a project needs a name that no other has" do
    [ [ "", "Name can't be blank" ], [ " main\u00a0", "Name has already been taken" ] ].each do |name, words|
      assert_no_difference -> { Project.count } do
        post projects_path, params: { project: { name: } }
      end
      assert_select ".field-error", words
    end
  end

  test "the owner sees all projects, with a way into those that they are in" do
    make_project "Payments", users: [ @owner, users(:two) ]
    make_project "Platform", users: [ users(:two) ]

    get projects_path

    assert_equal [ "Main 4 users", "Payments 2 users", "Platform 1 user · you are not in it" ],
      css_select(".list-head").map { |head| head.text.squish }
    assert_equal [ "Main", "Payments" ], css_select(".list-title a").map(&:text)

    get account_path
    assert_select ".panel", /This postie has 3 projects\. You are in 2 of them\./
  end

  test "another name shows at once" do
    payments = make_project("Payments", users: [ @owner ])

    patch project_path(payments), params: { project: { name: "" } }
    assert_select "h1", "Payments"
    assert_select ".field-error", "Name can't be blank"

    patch project_path(payments), params: { project: { name: "Billing" } }
    follow_redirect!
    assert_select "h1", "Billing"
    assert_equal "one@example.com renamed Billing", Change.last.sentence
  end

  test "only an empty project can be deleted" do
    payments = make_project("Payments", users: [ @owner ])
    source = payments.sources.create!(name: "invoices", kind: "generic")
    destination = Destination::Slack.create!(project: payments, name: "alerts", webhook_url: "http://127.0.0.1:9/a")

    get edit_project_path(payments)
    assert_select ".note", "To delete Payments, first delete its 1 source and 1 destination."
    assert_select ".note a[href=?]", sources_path(payments), "1 source"
    assert_select "dialog form", false

    delete project_path(payments)
    assert_redirected_to edit_project_path(payments)
    assert_equal "Payments was not deleted.", flash[:alert]

    [ source, destination ].each(&:delete_later)
    get edit_project_path(payments)
    assert_select ".note", /being deleted\. In a minute or two you can delete the project/
    delete project_path(payments)
    assert Project.exists?(payments.id), "an undo can still bring the source back"
  end

  test "an empty project goes with its log, its drafts and its place for each user" do
    payments = make_project("Payments", users: [ @owner, users(:two) ])
    payments.sources.create!(name: "invoices", kind: "generic").tap(&:delete_later).destroy!
    Draft.create!(project: payments, user: @owner, kind: "slack")

    get edit_project_path(payments)
    assert_select "dialog p", /Nothing is in it any more\..*its 2 users stay in postie/m
    delete project_path(payments)

    assert_redirected_to account_path, "the last project is all that there is again"
    assert_equal [ projects(:main) ], Project.all
    assert_equal [ 0, 0 ], [ payments.change_log.count, payments.drafts.count ]
    assert User.exists?(users(:two).id)
    assert_equal "one@example.com deleted the project Payments", Change.last.sentence
    follow_redirect!
    assert_select "[role=status].visually-hidden", "Deleted Payments."
  end

  test "the last project stays, since nobody could work without one" do
    main = projects(:main)
    main.sources.destroy_all
    main.destinations.destroy_all

    get edit_project_path(main)
    assert_select ".note", "Main is the only project, so it cannot be deleted."
    assert_select "dialog form", false
    delete project_path(main)

    assert_redirected_to edit_project_path(main)
    assert_equal "Main was not deleted.", flash[:alert]
    assert_equal [ main ], Project.all
  end

  test "whoever is in several projects goes from one to another, and sees where something failed" do
    payments = make_project("Payments", users: [ users(:two) ])
    make_project "Platform", users: [ @owner ]
    source = payments.sources.create!(name: "invoices", kind: "generic")
    receive_event source, { connect(source) => :failed }
    sign_in_as users(:two)

    get sources_path

    assert_select ".project-menu summary[title=?]", "Project Main, change"
    assert_equal [ [ wire_path, "Main", "true" ], [ wire_path(payments), "Payments1 failed", nil ] ], ways_to_projects
  end

  test "the list of the owner ends with all projects, also of an owner who is in one" do
    make_project "Platform", users: [ users(:two) ]

    get sources_path

    assert_equal [ [ wire_path, "Main", "true" ], [ projects_path, "All projects", nil ] ], ways_to_projects
  end

  test "whoever is in one of several projects sees its name, and nothing of the others" do
    make_project "Payments", users: [ @owner ]
    sign_in_as users(:two)

    get sources_path

    assert_select "a.shell-project[href=?][title=Main]", wire_path, "Main"
    assert_select ".project-menu", false
    assert_not_includes response.body, "Payments"
  end

  test "an admin names and deletes their own project, and gets there from the list of theirs" do
    payments = make_project("Payments", users: [ users(:two) ])
    payments.memberships.sole.update!(admin: true)
    sign_in_as users(:two)

    get sources_path
    assert_equal [ "Main", "Payments" ], ways_to_projects.map(&:second), "they are no admin of Main"
    get sources_path(payments)
    assert_equal [ edit_project_path(payments), "Edit Payments", nil ], ways_to_projects.last

    patch project_path(payments), params: { project: { name: "Billing" } }
    assert_redirected_to edit_project_path(payments)
    delete project_path(payments)
    2.times { follow_redirect! }
    assert_equal wire_path, path
    assert_select "[role=status]", /Deleted Billing\./
    assert_equal [ projects(:main) ], Project.all
  end

  test "for anybody who is neither the owner nor an admin there are no such addresses" do
    sign_in_as users(:two)
    main = project_path(projects(:main))

    [ projects_path, new_project_path, "#{main}/edit" ].each do |path|
      get path
      assert_response :not_found
    end
    assert_no_changes -> { Project.pluck(:name) } do
      post projects_path, params: { project: { name: "Payments" } }
      patch main, params: { project: { name: "Payments" } }
      delete main
      assert_response :not_found
    end
  end

  test "postie opens the project that a person looked at last" do
    payments = make_project("Payments", users: [ @owner ])
    sign_in_as @owner
    get root_path
    assert_redirected_to wire_path(projects(:main)), "the first by name"

    get sources_path(payments)
    assert_select "meta[name=project][content='#{payments.id}']"
    cookies[:project_id] = payments.id # as project.js does
    get account_path
    assert_select ".shell-project-name", "Payments"
    assert_select "meta[name=project]", false
    get root_path
    assert_redirected_to wire_path(payments)

    payments.memberships.delete_all
    get root_path
    assert_redirected_to wire_path(projects(:main))
  end

  test "somebody who is in no project reads so on every page, and can sign out" do
    users(:two).memberships.destroy_all
    sign_in_as users(:two)

    [ root_path, wire_path, account_path, projects_path, "/nowhere" ].each do |path|
      get path

      assert_response :forbidden
      assert_select "h1", "You have no access yet"
      assert_select "p", /Ask somebody who uses this postie to add two@example\.com/
      assert_not_includes response.body, "Main"
    end

    delete session_path
    assert_redirected_to new_session_path
  end

  test "an owner who is in no project still has the list of them" do
    Membership.where(user: @owner).delete_all

    get root_path
    assert_redirected_to projects_path
    follow_redirect!
    assert_equal [ "Your account" ], css_select(".shell-place-label").map(&:text)

    get account_path
    assert_response :success
  end

  test "an address that is not there says so, and what may be the reason" do
    get "/nowhere"
    assert_response :not_found
    assert_select "h1", "There is nothing here"
    assert_select ".empty-state-body", "The address is wrong, or what was here is gone."

    payments = make_project("Payments", users: [ users(:two) ])
    get source_path(1, project_id: payments)
    assert_response :not_found
    assert_select ".empty-state-body", /or it belongs to a project that you are not in/
    assert_select "title", "Nothing here · Postie"
    assert_select ".shell-project-name", "Main"
  end

  private
    def make_project(name, users:)
      Project.create!(name:, users:)
    end

    def ways_to_projects
      css_select(".project-menu .menu-item").map { |item| [ item["href"], item.text.squish, item["aria-current"] ] }
    end
end
