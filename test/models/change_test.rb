require "test_helper"

class ChangeTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  setup do
    @source, @destination, @person = sources(:github), destinations(:deploys), users(:one)
    @connection = Connection.create!(source: @source, destination: @destination, transform: sending("A push"))
    Current.session = @person.sessions.create!
  end

  test "a change says who made it, what it was before and what it is since" do
    @source.update!(name: "GitHub main")
    change = Change.last

    assert_equal [ @person.id, "one@example.com", "GitHub main" ], [ change.actor_id, change.actor_name, change.subject_name ]
    assert_equal [ "renamed", "Renamed" ], [ change.did, change.done ]
    assert_equal [ [ "Name", "github", "GitHub main" ] ], read(change)
  end

  test "each change of the setup has its own words" do
    http = Destination::Http.create!(name: "orders", url: "https://api.example.com/orders")
    other = Destination::Slack.create!(name: "alerts", webhook_url: "https://hooks.slack.com/services/T0/B0/x")
    person = User.create!(email_address: "mina@example.com")
    watch = watching

    {
      -> { Source.create!(name: "Shop") } => "added the source",
      -> { Watch.for_new_source(name: "Deploys", url: "https://status.example.com/feed.xml").save! } => "added the source",
      -> { watch.change(name: "Releases of today") } => "renamed",
      -> { watch.change(url: "https://status.example.com/other.xml") } => "changed the watched URL of",
      -> { watch.change(every: 60) } => "changed how often postie checks",
      -> { watch.change(sign_in: "bearer", token: "canary") } => "changed the setup of",
      -> { watch.change(items_path: "data.deploys") } => "changed the setup of",
      -> { watch.change(url: "https://other.example.com/feed.xml", sign_in: "none") } => "changed the watched URL of",
      -> { @source.update!(kind: "stripe") } => "changed the kind of",
      -> { @source.replace_token } => "replaced the URL of",
      -> { @source.replace_token(keep: 1.hour) } => "replaced the URL of",
      -> { @source.retired_credentials.sole.destroy! } => "stopped the old URL of",
      -> { @source.update!(signature_check: "stripe") } => "turned on signature checks for",
      -> { @source.paste_signing_secret("whsec_first") } => "saved the signing secret of",
      -> { @source.paste_signing_secret("whsec_second", keep: 1.hour) } => "replaced the signing secret of",
      -> { @source.retired_credentials.sole.destroy! } => "stopped the old secret of",
      -> { @source.update!(signature_check: "github") } => "changed the signature check of",
      -> { @source.update!(signature_check: nil) } => "turned off signature checks for",
      -> { @source.update!(name: "Both", kind: "generic") } => "changed the kind of",
      -> { http.update!(name: "Orders") } => "renamed",
      -> { http.update!(url: "https://api.example.com/v2/orders") } => "changed the setup of",
      -> { http.replace_signing_secret } => "replaced the signing secret of",
      -> { @connection.update!(transform: sending("Another push")) } => "changed the message of",
      -> { @connection.update!(destination: other) } => "moved",
      -> { @connection.update!(destination: @destination, transform: sending("A third one")) } => "changed the setup of",
      -> { @connection.pause } => "paused",
      -> { @connection.resume } => "resumed",
      -> { @connection.update!(bundle_over: 5) } => "switched on bursts for",
      -> { @connection.update!(bundle_over: 10, bundle_within: 300) } => "changed the bursts of",
      -> { @connection.update!(bundle_over: nil) } => "switched off bursts for",
      -> { person.update!(password: "a long password") } => "set the password of",
      -> { person.reload.update!(password: "another long password") } => "changed the password of",
      -> { person.update_handles([ { kind: "github", name: "mina" } ]) } => "changed the handles of",
      -> { person.deactivate } => "deactivated",
      -> { person.reactivate } => "reactivated",
      -> { person.update!(email_address: "mina.park@example.com") } => "changed the email address of",
      -> { @connection.destroy! } => "deleted the connection",
      -> { Connection.create!(source: @source, destination: other, transform: sending("A push")) } => "connected",
      -> { http.destroy! } => "deleted the destination",
      -> { @source.destroy! } => "deleted the source"
    }.each do |change, words|
      assert_difference -> { Change.count }, 1, words, &change
      assert_equal words, Change.last.did
    end
  end

  test "the time of a burst is in the log only with bursts on" do
    assert_equal %w[ Source Destination Message ], Change.at("connection:#{@connection.id}").sole.aspects.map(&:label)

    @connection.update!(bundle_over: 5, bundle_within: 300)
    assert_equal [ [ "Bundle a burst of", "none", "more than 5 events" ], [ "Burst within", "none", "5 minutes" ] ], read(Change.last)

    @connection.update!(bundle_over: nil)
    assert_equal [ [ "Bundle a burst of", "more than 5 events", "none" ], [ "Burst within", "5 minutes", "none" ] ], read(Change.last)
  end

  test "an old secret that stops with the signature check is in the same change" do
    @source.update!(signature_check: "stripe")
    @source.paste_signing_secret("whsec_first")
    @source.paste_signing_secret("whsec_second", keep: 1.hour)

    assert_difference(-> { Change.count }, 1) { @source.update!(signature_check: nil) }
    assert_equal "turned off signature checks for", Change.last.did
    assert_equal [ "Signature check", "Signing secret", "Old secret" ], Change.last.aspects.map(&:label)
  end

  test "a save of something that went meanwhile says that it is gone" do
    page = Source.find(@source.id)
    @source.destroy!

    assert_no_difference(-> { Change.count }) do
      assert_raises(ActiveRecord::RecordNotFound) { page.update!(name: "GitHub main") }
      page.destroy!
    end
  end

  test "nothing is written when nothing changes, or when the change does not happen" do
    assert_no_difference -> { Change.count } do
      @source.update!(name: @source.name)
      @source.touch
      @source.update(name: "")
      @destination.update!(webhook_url: "")
      users(:one).reactivate

      Source.transaction do
        @source.update!(name: "Gone")
        raise ActiveRecord::Rollback
      end
    end
  end

  test "several saves in one transaction are one change, from the first value to the last" do
    assert_difference -> { Change.count }, 1 do
      Source.transaction do
        @source.update!(name: "a")
        @source.update!(name: "b", kind: "generic")
      end
    end

    assert_equal [ [ "Name", "github", "b" ], [ "Kind", "GitHub", "Generic webhook" ] ], read(Change.last)
  end

  test "what one transaction takes back by itself says what it was all along" do
    Source.transaction do
      @source.update!(name: "a")
      Source.transaction(requires_new: true) do
        @source.update!(name: "b")
        raise ActiveRecord::Rollback
      end
    end

    assert_equal [ [ "Name", "github", "a" ] ], read(Change.last)
  end

  test "a first webhook that says what the source is, is a change by postie" do
    Current.session = nil
    source = Source.create!(name: Source::FIRST_NAME, kind: nil).tap { it.update_columns(kind: nil) }
    source.receive(Webhook.new(body: { id: "evt_1", object: "event", type: "invoice.paid" }.to_json))

    assert_equal [ "postie", nil, "set the kind of", "Stripe" ], Change.last.then { [ it.actor_name, it.actor_id, it.did, it.subject_name ] }
  end

  test "a watched URL is a part of its source, and the log says of a text in it only that it changed" do
    watch = watching(sign_in: "header", header_name: "x-api-key", header_value: "canary")
    created = Change.last
    assert_equal [ "added the source", "Releases" ], [ created.did, created.subject_name ]
    assert_equal [ [ "Name", "none", "Releases" ], [ "Kind", "none", "Watched URL" ], [ "URL", "none", "at example.com" ], [ "Minutes between checks", "none", "15" ],
      [ "Sign in", "none", "A header of its own" ], [ "Header name", "none", "saved" ], [ "Header value", "none", "saved" ] ], read(created)

    watch.change(name: "Deploys", url: "https://status.example.org/feed.xml", every: 60, sign_in: "basic", user: "canary", password: "canary", items_path: "data.canary", id_path: "canary")
    assert_equal [ [ "Name", "Releases", "Deploys" ], [ "URL", "at example.com", "at example.org" ], [ "Minutes between checks", "15", "60" ],
      [ "Path to the items", "none", "saved" ], [ "Path to the id of an item", "none", "saved" ], [ "Sign in", "A header of its own", "User and password" ],
      [ "Header name", "saved", "none" ], [ "Header value", "saved", "none" ], [ "User", "none", "saved" ], [ "Password", "none", "saved" ] ], read(Change.last)

    watch.source.reload.destroy!
    assert_equal [ [ "Name", "Deploys", "none" ], [ "Kind", "Watched URL", "none" ], [ "URL", "at example.org", "none" ] ], read(Change.last).first(3)
    assert_not_includes Change.where(subject_id: watch.source_id).map { it.aspects.to_json }.join, "canary"
  end

  test "a check of a watched URL, and what it finds, is no change" do
    watch = watching(url: "http://127.0.0.1:1/feed.xml")

    assert_no_difference -> { Change.count } do
      assert_not Watch.look_at(watch.id).passed
      Watch.find(watch.id).update!(etag: "an etag", last_modified: "today", looked_at: Time.current, failures: 0)
      watch.reload.seen_items.create!(key: "1")
      watch.change(every: watch.every)
    end
  end

  test "a change shows at everything that it touches, and at both ends of a move" do
    other = Destination::Slack.create!(name: "alerts", webhook_url: "https://hooks.slack.com/services/T0/B0/x")
    @connection.update!(destination: other)
    moved = Change.last

    [ @connection, @source, @destination, other ].each { assert_includes Change.at(it.change_place), moved }
    assert_not_includes Change.at(sources(:shop).change_place), moved
    assert_equal({ @destination => moved, other => moved, sources(:shop) => nil }, Change.newest_of([ @destination, other, sources(:shop) ]))
    assert_empty Change.newest_of([])
  end

  test "a connection says first that it goes with its source or its destination, and nothing else that a source touches does" do
    other = Connection.create!(source: sources(:shop), destination: @destination, transform: sending("An order"))
    @source.delete_later
    going = Change.last
    @connection.update!(transform: sending("Another push"))
    edited = Change.last

    assert_equal({ @connection => going, @source => going, @destination => edited }, Change.newest_of([ @connection, @source, @destination ]))
    assert_equal [ true, true, false, false ], [ @connection, @source, @destination, other ].map { going.takes?(it) }

    assert_nil Change::Undo.new(going, by: @person).run
    assert_equal "“Deleted by one@example.com” undone", Change.newest_of([ @source ])[@source].done
    assert_equal false, going.reload.takes?(@connection)
  end

  test "two people with one address after the other are two, and a person has the address of today first" do
    first = User.create!(email_address: "desk@example.com")
    Current.set(actor: first) { @source.update!(name: "a") }
    first.update!(email_address: "old-desk@example.com")
    second = User.create!(email_address: "desk@example.com")
    Current.set(actor: second) { @source.update!(name: "b") }
    Current.set(actor: "Okta") { @source.update!(name: "c") }

    assert_equal [ [ "Okta", "Okta" ], [ "desk@example.com", second.id.to_s ], [ "old-desk@example.com, earlier desk@example.com", first.id.to_s ], [ "one@example.com", @person.id.to_s ], [ "postie", "postie" ] ], Change.authors
    assert_equal [ "a" ], Change.by(first.id.to_s).map(&:subject_name)
  end

  test "a change outlives the person and the thing" do
    person = User.create!(email_address: "mina@example.com")
    Current.set(actor: person) { @source.update!(name: "GitHub main") }
    person.destroy!
    @source.destroy!
    renamed = Change.find_by!(actor_id: person.id)

    assert_equal [ "mina@example.com", "GitHub main" ], [ renamed.actor_name, renamed.subject_name ]
    assert_nil renamed.subject
  end

  test "a line of an older postie, of a part that has no words now, says that the setup changed, and why it has no undo" do
    stopped = Change::Aspect.new(name: "retired_credential.address", label: "Old address", was: Change::Side.word("works until 10:00 UTC on December 21"), is: Change::Side::NOTHING)
    change = Change.create!(subject: @source, subject_name: @source.name, action: "updated", aspects: [ stopped ], places: [ @source.change_place ], actor_name: @person.name)

    assert_equal [ "changed the setup of", "Setup changed" ], [ change.did, change.done ]
    assert_equal "What stopped cannot work again.", Change::Undo.new(change, by: @person).obstacle
  end

  test "a long value and many connections take little room" do
    @source.update_columns(name: "n" * 5000) # from before a name had a limit
    @source.update!(name: "m")
    assert_operator Change.last.then { it.subject_name.length + it.aspects.to_json.length }, :<, 500

    15.times { Connection.create!(source: @source, destination: @destination, transform: sending("A push")) }
    @source.update!(name: "GitHub")
    @source.destroy!
    assert_match(/\A(GitHub to deploys, ){10}and 6 more\z/, Change.last.aspects.last.was.text)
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

  private
    def watching(**)
      Watch.for_new_source(name: "Releases", url: "https://status.example.com/feed.xml", **).tap(&:save!)
    end

    def read(change)
      change.reload.aspects.map { [ it.label, it.was.text, it.is.text ] }
    end
end
