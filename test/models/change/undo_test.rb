require "test_helper"

class Change::UndoTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  setup do
    @source, @destination, @person = sources(:github), destinations(:deploys), users(:one)
    @connection = Connection.create!(source: @source, destination: @destination, transform: sending("A push"))
    Current.session = @person.sessions.create!
  end

  test "an undo puts the old state back, and is a change of its own" do
    http = Destination::Http.create!(name: "orders", url: "https://api.example.com/orders", sign_in: "none")
    bucket = Destination::S3.create!(name: "archive", bucket_url: "https://storage.example.com/events", access_key_id: "AKIAIOSFODNN7EXAMPLE", secret_access_key: "canary" * 5)
    other = Destination::Slack.create!(name: "alerts", webhook_url: "https://hooks.slack.com/services/T0/B0/x")
    mina = User.create!(email_address: "mina@example.com")
    mina.update_handles([ { kind: "github", name: "mina" }, { kind: "slack", name: "U024BE7LH" } ])
    watch = Watch.for_new_source(name: "Releases", url: "https://status.example.com/feed.xml").tap(&:save!)

    {
      -> { @source.update!(name: "GitHub main") } => @source,
      -> { @source.update!(kind: "stripe", name: "Stripe") } => @source,
      -> { @source.update!(signature_check: "github") } => @source,
      -> { @source.update!(signature_check: "stripe") } => @source,
      -> { @destination.update!(name: "releases") } => @destination,
      -> { http.update!(sign_in: "bearer", token: "canary") } => http,
      -> { http.update!(sign_in: "header", header_name: "x-api-key", header_value: "canary") } => http,
      -> { bucket.update!(region: "eu-central-1") } => bucket,
      -> { watch.change(every: 60, name: "Deploys") } => watch,
      -> { watch.change(sign_in: "basic", user: "canary", password: "canary") } => watch,
      -> { watch.change(sign_in: "header", header_name: "x-api-key", header_value: "canary", items_path: "data.deploys") } => watch,
      -> { watch.change(id_path: "number") } => watch,
      -> { @connection.update!(destination: other) } => @connection,
      -> { @connection.update!(source: sources(:shop)) } => @connection,
      -> { @connection.pause } => @connection,
      -> { @connection.update!(bundle_over: 5, bundle_within: 300) } => @connection,
      -> { mina.update_handles([ { kind: "github", name: "mina-park" }, { kind: "slack", name: "" } ]) } => mina,
      -> { mina.deactivate } => mina
    }.each do |change, thing|
      before = state(thing.reload)
      change.call
      made = Change.last
      assert_not_equal before, state(thing)

      assert_nil Change::Undo.new(made, by: @person).run, made.did
      assert_equal before, state(thing), made.did
      assert_empty made.places - Change.last.places, "the undo reaches every page of #{made.did}"
      assert_equal [ made, "undid “#{made.done} by one@example.com” on", "“#{made.done} by one@example.com” undone" ], Change.last.then { [ it.undoes, it.did, it.done ] }
      assert_equal "It is undone already.", Change::Undo.new(made.reload, by: users(:two)).run
      assert_equal "Make the change again instead.", Change::Undo.new(Change.last, by: @person).run
      assert_equal before, state(thing)
    end
  end

  test "an undo of what a watched URL lists begins with a first check, as a save does" do
    watch = Watch.for_new_source(name: "Releases", url: "https://status.example.com/feed.json").tap(&:save!)
    watch.change(items_path: "data.deploys")
    made = Change.last
    watch.update!(looked_at: 1.minute.ago, next_look_at: 1.hour.from_now, failures: 3)
    watch.seen_items.create!(key: "1")

    assert_nil Change::Undo.new(made, by: @person).run
    assert_equal [ nil, nil, 0, 0, true ], watch.reload.then { [ it.items_path, it.looked_at, it.failures, it.seen_items.count, it.next_look_at.past? ] }
  end

  test "an undo of a watched URL keeps the rules of its form" do
    watch = Watch.for_new_source(name: "Releases", url: "https://status.example.com/feed.json").tap(&:save!)
    watch.source.update_columns(name: "n" * 151) # from before a name had a limit
    watch.change(name: "Releases", every: 60)

    assert_equal "Name is too long (maximum is 150 characters).", Change::Undo.new(Change.last, by: @person).run
    assert_equal [ "Releases", 60 ], watch.reload.then { [ it.name, it.every ] }
  end

  test "a person who comes back by an undo, and goes by one" do
    mina = User.create!(email_address: "mina@example.com")
    mina.deactivate
    mina.reactivate
    mina.sessions.create!

    assert_nil Change::Undo.new(Change.last, by: @person).run
    assert mina.reload.deactivated_at?
    assert_empty mina.sessions
  end

  test "an undo of a pause resumes, so what waited goes out" do
    @connection.pause
    held = @source.events.create!(headers: {}, body: "{}").deliveries.sole
    held.update_columns(next_attempt_at: 1.hour.ago, give_up_at: 1.minute.from_now)

    assert_nil Change::Undo.new(Change.last, by: @person).run
    assert_not @connection.reload.paused?
    assert_operator held.reload.give_up_at, :>, 2.days.from_now
    assert_enqueued_with job: LineJob, args: [ @destination.id, @destination.reload.next_turn_at.floor(6) ]
  end

  test "a take-back reaches every page that the deletion reached, so none of them says the deletion last" do
    shop_orders = Connection.create!(source: sources(:shop), destination: @destination, transform: sending("An order"))
    @destination.delete_later
    deletion = Change.last
    assert_equal [ deletion ] * 4, Change.newest_of([ @destination, @connection, shop_orders, @source ]).values

    assert_nil Change::Undo.new(deletion, by: users(:two)).run
    kept = Change.last
    assert_equal [ deletion, "kept" ], [ kept.undoes, kept.action ]
    assert_empty deletion.places - kept.places
    assert_equal [ kept ] * 5, Change.newest_of([ @destination, @connection, shop_orders, @source, sources(:shop) ]).values
  end

  test "what cannot come back says why, and stays as it is" do
    http = Destination::Http.create!(name: "orders", url: "https://api.example.com/orders", sign_in: "bearer", token: "canary-1")
    matrix = Destination::Matrix.create!(name: "room", homeserver: "https://matrix.example.org", room_id: "!abc:example.org", access_token: "canary")
    sqs = Destination::Sqs.create!(name: "queue", queue_url: "https://sqs.us-east-1.amazonaws.com/123456789012/orders", access_key_id: "AKIAIOSFODNN7EXAMPLE", secret_access_key: "canary" * 5)
    watch = Watch.for_new_source(name: "Releases", url: "https://status.example.com/feed.xml", sign_in: "bearer", token: "canary").tap(&:save!)
    mina = User.create!(email_address: "mina@example.com")
    fresh = Source.create!(name: "fresh").tap { it.update_columns(kind: nil) }.reload
    checked = Source.create!(name: "checked", kind: "stripe", signature_check: "stripe").tap { it.paste_signing_secret("whsec_one") }
    secret = ->(label) { "postie never keeps a secret, so it cannot put the old one back (#{label})." }
    typed = ->(label) { "postie did not keep the old one, because it is long or can have a key in it (#{label})." }

    {
      -> { Source.create!(name: "new") } => "It may have events by now. Delete it on its page instead.",
      -> { Destination::Http.create!(name: "new", url: "https://api.example.com") } => "It may have messages by now. Delete it on its page instead.",
      -> { Connection.create!(source: @source, destination: http, transform: { "mode" => "javascript", "code" => "return {}" }) } => "It may have sent by now. Delete it on its page instead.",
      -> { User.create!(email_address: "new@example.com") } => "Deactivate them instead. postie deletes nobody.",
      -> { @source.replace_token } => "postie never keeps an old URL, because whoever has it can send events.",
      -> { @source.replace_token(keep: 1.hour) } => "postie never keeps an old URL, because whoever has it can send events.",
      -> { @source.retired_credentials.sole.destroy! } => "What stopped cannot work again.",
      -> { fresh.update!(kind: "stripe") } => "Its next webhook would say again what sends to it.",
      -> { checked.paste_signing_secret("whsec_two") } => secret["Signing secret"],
      -> { checked.update!(signature_check: nil) } => secret["Signing secret"],
      -> { @connection.update!(transform: sending("Another push")) } => "the log keeps no message, because its code can have a key in it. The page of the connection has the last #{Connection::History::KEPT} under History.",
      -> { @destination.update!(webhook_url: "https://hooks.slack.com/services/T0/B0/y") } => secret["Webhook URL"],
      -> { http.update!(token: "canary-2", name: "Orders") } => secret["Token"],
      -> { http.update!(sign_in: "none") } => secret["Token"],
      -> { http.replace_signing_secret } => secret["Signing secret"],
      -> { http.update!(url: "https://api.example.com/in", name: "orders in") } => typed["Endpoint URL"],
      -> { matrix.update!(room_id: "!def:example.org") } => typed["Room ID"],
      -> { sqs.update!(access_key_id: "AKIAI44QH8DHBEXAMPLE") } => typed["Access key ID"],
      -> { watch.change(url: "https://status.example.com/other.xml", every: 60) } => typed["URL"],
      -> { watch.change(sign_in: "none") } => secret["Token"],
      -> { mina.update!(email_address: "mina.park@example.com") } => "The address comes from your identity provider. Change it there.",
      -> { mina.update!(password: "a long password") } => "postie never keeps a password.",
      -> { mina.update!(oidc_issuer: "https://id.example.com", oidc_subject: "canary") } => "Their next sign-in with SSO would link it again.",
      -> { http.destroy! } => "Its secrets and connections went with it.",
      -> { @connection.destroy! } => "Its deliveries went with it."
    }.each do |change, why|
      change.call
      made = Change.last
      before = everything

      assert_equal why, Change::Undo.new(made, by: @person).obstacle
      assert_equal why, Change::Undo.new(made, by: @person).run
      assert_equal before, everything, why
    end
  end

  test "a secret that was not there before goes again with an undo, but not the only thing that changed" do
    @source.update!(signature_check: "stripe")
    turned_on = Change.last
    @source.paste_signing_secret("whsec_first")

    assert_equal "postie does not take a secret away (Signing secret).", Change::Undo.new(Change.last, by: @person).obstacle
    assert_equal "It would also undo a later change (Signing secret).", Change::Undo.new(turned_on, by: @person).run
    assert_equal [ "stripe", "whsec_first" ], @source.reload.then { [ it.signature_check, it.signing_secret ] }
  end

  test "an undo does not throw away what somebody changed later" do
    @source.update!(name: "a")
    first = Change.last
    @source.update!(name: "b")

    assert_equal "It changed again since.", Change::Undo.new(first, by: @person).run
    assert_equal "b", @source.reload.name

    @source.update!(kind: "stripe")
    @source.update!(name: "a")
    assert_nil Change::Undo.new(first, by: @person).run
    assert_equal [ "github", "stripe" ], @source.reload.then { [ it.name, it.kind ] }
  end

  test "a hidden value that changed later stops an undo, though it looks the same" do
    http = Destination::Http.create!(name: "orders", url: "https://api.example.com/orders")
    http.update!(sign_in: "bearer", token: "canary-1")
    made = Change.last
    http.update!(token: "canary-2")

    assert_equal "It changed again since.", Change::Undo.new(made, by: @person).run
    assert_equal "canary-2", http.reload.token
  end

  test "a new name of an end is no change of where a connection goes" do
    other = Destination::Slack.create!(name: "alerts", webhook_url: "https://hooks.slack.com/services/T0/B0/x")
    @connection.update!(destination: other)
    moved = Change.last
    [ @destination, other ].each { it.update!(name: "#{it.name} 2") }

    assert_nil Change::Undo.new(moved, by: @person).run
    assert_equal @destination, @connection.reload.destination
  end

  test "the saved secrets of an endpoint do not go back to another place" do
    http = Destination::Http.create!(name: "orders", url: "https://one.example.com/orders")
    http.update!(url: "https://two.example.com/orders")
    moved = Change.last
    http.update!(sign_in: "bearer", token: "canary")
    before = state(http)

    assert_match "postie did not keep the old one", Change::Undo.new(moved, by: @person).run
    assert_equal before, state(http)
  end

  test "a name that somebody else has now" do
    mina, ravi = %w[ mina ravi ].map { User.create!(email_address: "#{it}@example.com") }
    mina.update_handles([ { kind: "github", name: "octo" } ])
    mina.update_handles([ { kind: "github", name: "mina" } ])
    renamed = Change.last
    ravi.update_handles([ { kind: "github", name: "octo" } ])

    assert_equal "GitHub login belongs to another person.", Change::Undo.new(renamed, by: @person).run
    assert_equal "mina", mina.handles.sole.name
    assert_equal ravi.id, Change.last.subject_id
  end

  test "an end that is gone, and a thing that is gone" do
    other = Destination::Slack.create!(name: "alerts", webhook_url: "https://hooks.slack.com/services/T0/B0/x")
    @connection.update!(destination: other)
    moved = Change.last
    @destination.destroy!
    assert_equal "deploys is deleted.", Change::Undo.new(moved, by: @person).run

    @connection.destroy!
    assert_equal "github to alerts is deleted.", Change::Undo.new(moved, by: @person).run
  end

  test "an undo asks who may make the change" do
    mina = User.create!(email_address: "mina@example.com")
    mina.deactivate
    mina.reactivate

    assert_equal "You cannot deactivate yourself.", without_sso { Change::Undo.new(Change.last, by: mina).run }
    assert_not mina.reload.deactivated_at?
  end

  test "half of a change never comes back" do
    other = Destination::Slack.create!(name: "alerts", webhook_url: "https://hooks.slack.com/services/T0/B0/x")
    @connection.update!(source: sources(:shop), destination: other)
    made = Change.last
    own = Connection.instance_method(:put_back)
    Connection.define_method(:put_back) { |values| update(values.slice("source_id")) }

    assert_equal "postie could not put all of it back.", Change::Undo.new(made, by: @person).run
    assert_equal [ sources(:shop), other ], @connection.reload.then { [ it.source, it.destination ] }
  ensure
    Connection.define_method(:put_back, own)
  end

  private
    # All that a person set, and nothing that postie keeps for itself.
    def state(thing)
      thing.class.find(thing.id).then { [ it.attributes.except("updated_at", "deactivated_at", "next_look_at").deep_transform_values(&:presence).then { |all| all.merge("config" => all["config"]&.compact) }, it.try(:deactivated_at?), (it.name if it.is_a?(Watch)), it.try(:handles)&.map { |handle| [ handle.kind, handle.name ] }&.sort ] }
    end

    def everything
      [ Source, Watch, Destination, Connection, User, Handle, RetiredCredential, Change ].map { |model| model.order(:id).map(&:attributes) }
    end
end
