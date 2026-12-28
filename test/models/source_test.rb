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
    assert_equal [ "generic", "github" ], [ nil, "github" ].map { |kind| Source.create!(name: "new", kind:).kind }
    first = Project.create!(name: "Billing").sources.create!(name: "first", kind: "")
    assert_nil first.kind
  end

  test "the first webhook may tell the kind of the first source, and of one that still has none" do
    waiting = sources(:shop).tap { |source| source.update_columns(kind: nil) }

    assert waiting.kind_open?
    assert_not sources(:github).kind_open?
    assert_not projects(:main).sources.new.kind_open?

    assert Project.create!(name: "Billing").sources.new.kind_open?
  end

  test "a source has only a kind and a check that postie knows" do
    assert_equal [ :kind ], Source.new(name: "a", kind: "other").tap(&:validate).errors.attribute_names
    assert_equal [ :signature_check ], Source.new(name: "a", signature_check: "sns").tap(&:validate).errors.attribute_names
  end

  test "postie makes a secret of its own for each check" do
    source = sources(:github)

    secrets = %w[ github generic ].map do |check|
      source.update!(signature_check: check)
      assert source.signing_secret_made_at?
      source.signing_secret
    end
    assert_operator secrets.map(&:size).min, :>=, 32
    assert_equal secrets.uniq, secrets
  end

  test "an old secret goes with the check that it was for" do
    source = sources(:github)
    source.update!(signature_check: "github")
    source.remake_signing_secret(keep: 1.day)
    assert_equal 1, source.retired_credentials.count

    source.update!(signature_check: "generic")

    assert_empty source.retired_credentials.reload
  end

  test "a pasted secret replaces the one that postie made, and goes when the check goes" do
    source = sources(:github)
    source.update!(signature_check: "github")

    assert source.paste_signing_secret(" a pasted secret\n")
    assert_equal [ "a pasted secret", false ], [ source.reload.signing_secret, source.signing_secret_made_at? ]
    assert_not source.paste_signing_secret(" ")
    assert_equal "a pasted secret", source.reload.signing_secret

    source.update!(name: "renamed")
    assert_equal "a pasted secret", source.reload.signing_secret
    source.update!(signature_check: "")
    assert_equal [ nil, nil ], [ source.reload.signature_check, source.signing_secret ]
  end

  test "the database has no readable signing secret" do
    source = sources(:github)
    source.update!(signature_check: "github")

    assert_no_match source.signing_secret, Source.connection.select_value("SELECT signing_secret FROM sources WHERE id = #{source.id}")
  end
end
