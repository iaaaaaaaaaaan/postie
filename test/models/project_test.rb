require "test_helper"

class ProjectTest < ActiveSupport::TestCase
  setup do
    @billing = Project.create!(name: "Billing")
    @invoices = Source.create!(project: @billing, name: "invoices")
    @alerts = Destination::Slack.create!(project: @billing, name: "alerts", webhook_url: "http://127.0.0.1:9/alerts")
  end

  test "what comes of a source and a destination is in their project" do
    connection = Connection.create!(source: @invoices, destination: @alerts, transform: sending("Hello"))
    draft = Draft.of_connection(connection, users(:one)).tap(&:save!)
    causes = [ Cause.behind(:setup, @alerts), Cause.behind(:message, connection) ]
    changes = Change.where(subject: [ @invoices, @alerts, connection ])

    assert_equal [ @billing ] * 7, [ connection, draft, *causes, *changes ].map(&:project)
  end

  test "a person has one draft of a new connection in each project" do
    Draft.insert!({ user_id: users(:one).id, project_id: @billing.id, kind: "slack" })
    drafts = projects(:main).drafts
    here = drafts.of_new_connection(users(:one), source: sources(:github), destination: destinations(:deploys))

    assert_predicate here, :new_record?
    here.save!
    assert_equal [ @billing, projects(:main) ], users(:one).drafts.order(:id).map(&:project)
  end

  test "a person is in a project once" do
    assert_raises(ActiveRecord::RecordNotUnique) do
      Membership.insert!({ user_id: users(:one).id, project_id: projects(:main).id })
    end
  end

  test "a change of a person is in no project" do
    users(:two).deactivate

    assert_nil Change.last.project
  end

  {
    "a new one from here" => -> { new_connection(destination: @alerts) },
    "a new one to here" => -> { new_connection(source: @invoices) },
    "one that gets another destination" => -> { moved_connection(destination: @alerts) },
    "one that gets another source" => -> { moved_connection(source: @invoices) },
    "one that gets both" => -> { moved_connection(source: @invoices, destination: @alerts) }
  }.each do |which, between_two_projects|
    test "a connection never joins two projects: #{which}" do
      connection = instance_exec(&between_two_projects)

      assert_not connection.valid?
      assert_includes connection.errors.full_messages.to_sentence, "is in another project."
      assert_raises(ActiveRecord::InvalidForeignKey) { connection.save!(validate: false) }
    end
  end

  private
    def new_connection(source: sources(:github), destination: destinations(:deploys))
      Connection.new(source:, destination:, transform: sending("Hello"))
    end

    def moved_connection(ends)
      connection = new_connection.tap(&:save!)
      connection.assign_attributes(ends)
      connection
    end
end
