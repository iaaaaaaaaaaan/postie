require "test_helper"

class SourceTest < ActiveSupport::TestCase
  test "a source needs a name" do
    [ nil, "", " " ].each { |name| assert Source.new(name:).invalid?, name.inspect }
    assert Source.new(name: "github").valid?
  end

  test "each source gets its own token" do
    first, second = Array.new(2) { Source.create!(name: "github") }

    assert_operator first.token.size, :>=, 24
    assert_not_equal first.token, second.token
  end

  test "the database has no readable token, and still finds a source by its token" do
    source = Source.create!(name: "github")
    stored = Source.connection.select_value("SELECT token FROM sources WHERE id = #{source.id}")

    assert_no_match source.token, stored
    assert_equal source, Source.find_by(token: source.token)
  end

  test "a source after the first has a kind, generic unless a person picks another" do
    assert_equal [ "generic", "stripe" ], [ nil, "stripe" ].map { |kind| Source.create!(name: "new", kind:).kind }
    Source.delete_all
    assert_nil Source.create!(name: "first", kind: "").kind
  end

  test "a source has only a kind and a check that postie knows" do
    assert_equal [ :kind ], Source.new(name: "a", kind: "other").tap(&:validate).errors.attribute_names
    assert_equal [ :signature_check ], Source.new(name: "a", signature_check: "uptime").tap(&:validate).errors.attribute_names
  end

  test "postie makes the secret of a check, unless the sender makes it" do
    source = sources(:github)

    secrets = %w[ github generic ].map do |check|
      source.update!(signature_check: check)
      assert source.signing_secret_made?
      source.signing_secret
    end
    assert_operator secrets.map(&:size).min, :>=, 32
    assert_equal secrets.uniq, secrets

    %w[ stripe shopify ].each do |check|
      source.update!(signature_check: check)
      assert_equal [ nil, false ], [ source.signing_secret, source.signing_secret_made? ]
    end
  end

  test "a pasted secret replaces the one that postie made, and goes when the check goes" do
    source = sources(:github)
    source.update!(signature_check: "github")

    assert source.paste_signing_secret(" a pasted secret\n")
    assert_equal [ "a pasted secret", false ], [ source.reload.signing_secret, source.signing_secret_made? ]
    assert_not source.paste_signing_secret(" ")
    assert_equal "a pasted secret", source.reload.signing_secret

    source.update!(name: "renamed")
    assert_equal "a pasted secret", source.reload.signing_secret
    source.update!(signature_check: "")
    assert_equal [ nil, nil ], [ source.reload.signature_check, source.signing_secret ]
  end

  test "the database has no readable signing secret" do
    source = sources(:github)
    source.update!(signature_check: "stripe")
    source.paste_signing_secret("whsec_readable")

    assert_no_match "whsec_readable", Source.connection.select_value("SELECT signing_secret FROM sources WHERE id = #{source.id}")
  end

  test "recent events are the newest ones, as many as fit in the budget as the editor gets them" do
    source = sources(:github)
    events = Array.new(3) { |i| source.events.create!(headers: {}, body: { n: i, pad: "x" * 100 }.to_json) }
    size = events.last.envelope.to_json.bytesize

    assert_equal [ events[2], events[1], events[0], events(:push) ], source.recent_events.to_a
    stub_const(Source, :RECENT_EVENTS, 2) { assert_equal events.last(2).reverse, source.recent_events.to_a }
    stub_const(Source, :RECENT_BYTES, size * 2) { assert_equal events.last(2).reverse, source.recent_events.to_a }
    stub_const(Source, :RECENT_BYTES, size - 1) { assert_equal [ events(:push) ], source.recent_events.to_a }
  end

  test "recent events skip the ones that are too large, and go on to the older ones" do
    source = sources(:github)
    large = source.events.create!(headers: {}, body: { pad: "x" * Source::RECENT_BYTES }.to_json)
    grows = source.events.create!(headers: {}, body: JSON.generate(pad: "<" * (Source::RECENT_BYTES / 3)))
    small = source.events.create!(headers: {}, body: "{}")

    assert_equal [ small, events(:push) ], source.recent_events.to_a
    stub_const(Source, :RECENT_EVENTS, 3) { assert_equal [ small ], source.recent_events.to_a }
    assert_operator grows.body.bytesize, :<, Source::RECENT_BYTES
    assert_operator large.body.bytesize, :>, Source::RECENT_BYTES
  end

  test "the recent kind is that of the newest event that the editor gets, also when the source has another" do
    source = sources(:github)
    assert_nil sources(:shop).recent_kind
    assert_equal "github", source.recent_kind

    source.receive(Webhook.new(body: { object: "event", type: "invoice.paid" }.to_json))
    assert_equal "stripe", source.recent_kind
    source.events.create!(headers: {}, body: { monitor: "api", status: "down", pad: "x" * Source::RECENT_BYTES }.to_json)
    assert_equal "stripe", source.recent_kind
    source.receive(Webhook.new(body: { hello: "postie" }.to_json))
    assert_equal "generic", source.recent_kind
  end

  test "the recent kind of an event that takes more memory than a transform has is unknown" do
    event = sources(:github).events.create!(headers: {}, body: { object: "event", items: [ {} ] * 600_000 }.to_json)

    assert_equal [ event ], sources(:github).recent_events.first(1)
    assert_nil sources(:github).recent_kind
  end

  test "the budget of recent events counts < > & as the six bytes each that the editor gets" do
    source = sources(:github)
    events = Array.new(3) { source.events.create!(headers: {}, body: JSON.generate(text: "<&>" * 100)) }

    stub_const(Source, :RECENT_BYTES, events.last.envelope.to_json.bytesize * 2) { assert_equal events.last(2).reverse, source.recent_events.to_a }
  end
end
