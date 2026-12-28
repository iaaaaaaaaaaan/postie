require "test_helper"
require "test_helpers/flow_parts_test_helper"

class DraftTest < ActiveSupport::TestCase
  include FlowPartsTestHelper

  setup do
    @github, @shop, @slack = sources(:github), sources(:shop), destinations(:deploys)
    @endpoint = Destination::Http.create!(name: "billing", url: "https://api.example.com/hooks")
    @discord = Destination::Discord.create!(name: "ops", webhook_url: "https://discord.com/api/webhooks/1/a")
    @connection = Connection.create!(source: @github, destination: @slack, transform: sending("Pushed"))
  end

  test "a draft is there only while it differs from what postie does" do
    draft = write(draft_of_connection, text: "Pushed again")
    assert_equal "Pushed again", said_by(draft_of_connection)

    write(draft, text: "Pushed")

    assert_empty Draft.all
    assert_equal "Pushed", said_by(draft_of_connection)
  end

  test "each person has a draft of their own, and another one of a new connection" do
    write draft_of_connection, text: "Mine"
    write draft_of_new_connection(users(:one), source: @github, destination: @slack), text: "New"

    assert_equal "Pushed", said_by(Draft.of_connection(@connection, users(:two)))
    assert_equal "New", said_by(draft_of_new_connection(users(:one), source: @shop, destination: @endpoint))
    assert_raises(ActiveRecord::RecordNotUnique) { Draft.insert!({ user_id: users(:one).id, project_id: projects(:main).id, kind: "slack" }) }
  end

  test "what a person made for one kind of destination is there again when they come back to it" do
    draft = write(draft_of_connection, text: "Hi @here", parts: [ words("Hi "), mention("here") ])

    move draft, @discord
    assert_equal [ "Hi", [ "@here" ] ], [ said_by(draft), draft.left_out ]

    move draft, @slack
    assert_equal [ words("Hi "), mention("here") ], parts_of(draft)
    assert_not draft.kept?

    move draft, @discord
    write draft, text: "For Discord"
    move draft, @slack
    move draft, @discord
    assert_equal "For Discord", said_by(draft)
  end

  test "a version takes the place of the draft, which is one step back" do
    @connection.update!(transform: sending("Pushed twice"))
    draft = write(draft_of_connection, text: "Mine")

    draft.use_version @connection.versions.last
    assert_equal [ "Pushed", [ @connection.versions.last ] ], [ said_by(draft), draft.versions_like ]

    draft.use_kept
    assert_equal "Mine", said_by(draft)
  end

  test "a version that the draft says already leaves nothing to go back to" do
    @connection.update!(transform: sending("Pushed twice"))
    draft = draft_of_connection

    draft.use_version @connection.versions.last

    assert_not draft.kept?
  end

  test "a draft knows that somebody saved the connection after it began, and not that somebody paused it" do
    draft = write(draft_of_connection, text: "Mine")

    @connection.pause
    assert_not draft.reload.outdated?

    @connection.update!(transform: sending("Theirs"))
    assert_predicate Draft.find(draft.id), :outdated?
  end

  # Nobody had changed anything on the page when somebody else saved.
  test "a draft that begins on an old page is outdated from the start" do
    began_from = @connection.setup_digest
    @connection.update!(transform: sending("Theirs"))

    assert_predicate write(draft_of_connection, text: "Mine", began_from:), :outdated?
  end

  test "the first message fits what sends to the source, until a person changes it" do
    draft = draft_of_new_connection(users(:one), source: @shop, destination: @slack)
    assert_equal Transform.starter("slack", "generic"), draft.result.transform

    draft.write("source_id" => @github.id, "sender" => "generic")
    assert_equal [ "github", "filter" ], [ draft.sender, draft.flow.steps.first["type"] ]

    draft.write("sender" => "github", "texts" => { "s2" => [ words("Mine") ].to_json })
    draft.write("source_id" => @shop.id, "sender" => "github")
    assert_equal "Mine", said_by(draft)
  end

  # The page has the first message for any sender when the first event of GitHub comes in.
  test "a message that a person began before the first event stays theirs" do
    draft = draft_of_new_connection(users(:one), source: @github, destination: @slack)

    draft.write("sender" => "generic", "texts" => { "s1" => [ words("Mine") ].to_json })

    assert_equal "Mine", said_by(draft)
  end

  test "a draft outlives its source and its destination, and not its connection or its person" do
    fresh = write(draft_of_new_connection(users(:two), source: @shop, destination: @endpoint), text: "{}")
    [ @shop, @endpoint ].each(&:destroy!)
    assert_equal [ nil, nil, "{}" ], fresh.reload.then { |draft| [ draft.source, draft.destination, said_by(draft) ] }

    write draft_of_connection, text: "Mine"
    @connection.destroy!
    assert_equal [ fresh ], Draft.all
  end

  test "a draft is there again after an undo, and goes with its connection" do
    write draft_of_connection, text: "Mine"
    @connection.delete_later
    undo_deletion_of @connection
    assert_equal "Mine", said_by(draft_of_connection)

    @connection.delete_later
    travel 31.seconds
    Deletable.finish_deletions
    assert_empty Draft.all
  end

  test "the draft of a new connection has no end that is deleted, until an undo brings it back" do
    write draft_of_new_connection(users(:one), source: @shop, destination: @endpoint), text: "New"
    [ @shop, @endpoint ].each(&:delete_later)
    assert_equal [ nil, nil, "New" ], ends_and_words_of(Draft.sole)

    [ @shop, @endpoint ].each { |thing| undo_deletion_of thing }
    assert_equal [ @shop, @endpoint, "New" ], ends_and_words_of(Draft.sole)

    @shop.reload.delete_later
    travel 31.seconds
    Deletable.finish_deletions
    assert_equal [ nil, @endpoint, "New" ], ends_and_words_of(Draft.sole)

    @endpoint.reload.delete_later
    draft = Draft.sole
    move draft, @endpoint
    assert_nil draft.destination, "A page from before can still offer it."
  end

  private
    def ends_and_words_of(draft)
      [ draft.source, draft.destination, said_by(draft) ]
    end

    def undo_deletion_of(thing)
      assert thing.reload.last_change.undo
    end

    def draft_of_new_connection(user, source:, destination:)
      projects(:main).drafts.of_new_connection(user, source:, destination:)
    end

    def draft_of_connection
      Draft.of_connection(@connection.reload, users(:one))
    end

    def write(draft, text:, parts: [ words(text) ], began_from: draft.began_from)
      step = draft.flow.sends.first["id"]
      draft.write("sender" => draft.sender, "began_from" => began_from, "texts" => { step => parts.to_json })
      draft.tap(&:keep)
    end

    def move(draft, destination)
      draft.write("sender" => draft.sender, "began_from" => draft.began_from, "destination_id" => destination.id)
      draft.keep
    end

    def parts_of(draft)
      draft.flow.text_of(draft.flow.sends.first).parts
    end

    def said_by(draft)
      parts_of(draft).pluck("text").join
    end
end
