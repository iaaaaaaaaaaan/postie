require "test_helper"

class ChangeTest < ActiveSupport::TestCase
  setup do
    @source, @destination, @person = sources(:github), destinations(:deploys), users(:one)
    @connection = Connection.create!(source: @source, destination: @destination, transform: sending("A push"))
    Current.session = @person.sessions.create!
  end

  test "a change says who made it, what it was before and what it is since" do
    @source.update!(name: "GitHub main")

    assert_equal "one@example.com renamed GitHub main", Change.last.sentence
    assert_equal({ "name" => [ "github", "GitHub main" ] }, Change.last.details)

    User.create!(email_address: "mina@example.com", full_name: "Mina Park").deactivate
    assert_equal "one@example.com deactivated Mina Park", Change.last.sentence
  end

  test "each change of the setup has its own words" do
    http = Destination::Http.create!(name: "orders", url: "https://api.example.com/orders")
    alerts = Destination::Slack.create!(name: "alerts", webhook_url: "https://hooks.slack.com/services/T0/B0/x")
    mina = User.create!(email_address: "mina@example.com")

    {
      -> { Source.create!(name: "Shop") } => "added the source",
      -> { @source.update!(name: "Topic", kind: "generic") } => "changed the kind of",
      -> { @source.replace_token(keep: 1.hour) } => "replaced the URL of",
      -> { @source.retired_credentials.sole.destroy! } => "stopped the old URL of",
      -> { @source.update!(signature_check: "github") } => "turned on signature checks for",
      -> { @source.paste_signing_secret("a secret", keep: 1.hour) } => "replaced the signing secret of",
      -> { @source.retired_credentials.sole.destroy! } => "stopped the old secret of",
      -> { @source.update!(signature_check: "generic") } => "changed the signature check of",
      -> { @source.change_check("") } => "turned off signature checks for",
      -> { http.update!(name: "Orders") } => "renamed",
      -> { http.update!(url: "https://api.example.com/v2/orders") } => "changed the setup of",
      -> { http.replace_signing_secret } => "replaced the signing secret of",
      -> { @connection.update!(transform: sending("Another push")) } => "changed the message of",
      -> { @connection.update!(destination: alerts) } => "changed the destination of",
      -> { @connection.update!(source: sources(:shop)) } => "changed the source of",
      -> { @connection.pause } => "paused",
      -> { @connection.resume } => "resumed",
      -> { mina.update!(password: "a long password") } => "changed the password of",
      -> { mina.update!(oidc_issuer: "https://id.example.com", oidc_subject: "mina") } => "linked SSO to",
      -> { mina.update!(email_address: "mina.park@example.com") } => "changed the email address of",
      -> { mina.provision(active: false) } => "deactivated",
      -> { mina.provision(active: true) } => "activated",
      -> { mina.memberships.create!(project: projects(:main)) } => "added the user",
      -> { mina.memberships.sole.update!(admin: true) } => "gave admin rights to",
      -> { mina.memberships.sole.update!(admin: false) } => "took admin rights from",
      -> { @source.delete_later } => "deleted the source",
      -> { Change.last.undo } => "restored the source"
    }.each do |change, words|
      assert_difference -> { Change.count }, 1, words, &change
      assert_equal words, Change.last.did
    end
  end

  test "nothing is written when nothing changes, or when the change does not happen" do
    endpoint = Destination::Http.create!(name: "orders", url: "https://api.example.com/orders", sign_in: "none")

    assert_no_difference -> { Change.count } do
      @source.update!(name: @source.name)
      @source.touch
      @source.update(name: "")
      @destination.update!(webhook_url: "")
      endpoint.update!(most_per_second: "")
      @destination.update!(health: "down")
      users(:one).reactivate

      Source.transaction do
        @source.update!(name: "Gone")
        raise ActiveRecord::Rollback
      end
    end
  end

  test "a first webhook that says what the source is, is a change by postie" do
    Current.session = nil
    source = Source.create!(name: Source::FIRST_NAME).tap { it.update_columns(kind: nil) }
    source.receive(Webhook.new(headers: { "x-github-event" => "push" }, body: "{}"))

    assert_equal "postie changed the kind of GitHub", Change.last.sentence
  end

  test "the changes of a source or a destination have those of the connections that it has now" do
    alerts = Destination::Slack.create!(name: "alerts", webhook_url: "https://hooks.slack.com/services/T0/B0/x")
    @connection.update!(destination: alerts)
    moved = Change.last

    [ @connection, @source, alerts ].each { |thing| assert_includes Change.at(thing.change_place), moved }
    [ @destination, sources(:shop) ].each { |thing| assert_not_includes Change.at(thing.change_place), moved }
    @connection.delete_later
    assert_not_includes Change.at(@source.change_place), moved
  end

  test "a change outlives the person and the thing" do
    mina = User.create!(email_address: "mina@example.com")
    @source.update!(name: "Repository")
    Current.set(actor: mina) { @source.update!(name: "GitHub main") }
    renamed = Change.last
    mina.destroy!
    delete_for_good @source

    assert_equal "mina@example.com renamed GitHub main", renamed.reload.sentence
    assert_nil renamed.subject
    assert_equal "GitHub main", Change.last_name_of("Source", @source.id)
  end

  test "the log keeps a year, and no more than its limit" do
    Change.delete_all
    old, *kept = Array.new(4) { |i| @source.update!(name: "name #{i}") && Change.last }
    old.update_columns(created_at: 1.year.ago - 1.minute)

    Change.expire
    assert_equal kept, Change.order(:id)

    stub_const(Change, :KEPT, 2) { Change.expire }
    assert_equal kept.last(2), Change.order(:id)
  end
end
