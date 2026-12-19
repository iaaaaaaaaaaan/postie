require "test_helper"

# No secret gets into the change log, in no way that it changes, and none gets from there into a page or into postie's own
# log. A new kind of destination and a new field are in this test by themselves.
class ChangeSecretsTest < ActionDispatch::IntegrationTest
  # The fields of a destination that the log keeps as they are. Whoever adds one says here that it lets nobody in.
  SHOWN = {
    "telegram" => %w[ chat_id ], "matrix" => %w[ room_id ], "github_issues" => %w[ repository ], "linear" => %w[ team ],
    "s3" => %w[ region ], "http" => %w[ sign_in header_name ]
  }

  setup { sign_in_as users(:one) }

  test "the log keeps a value of no field that can let someone in" do
    Destination.kinds.each do |kind|
      shown = kind.fields.select { |field| kind.new(name: "team").side_of(field.name.to_s, "canary").whole? }

      assert_equal SHOWN.fetch(kind.kind, []), (shown.reject { it.as.in?(%i[ url email ]) }).map { it.name.to_s }, kind
    end
  end

  test "no secret of any kind of destination is in the change log or on its page, when it is new, when it changes and when it goes" do
    Destination.kinds.each do |kind|
      hidden = kind.fields.map { it.name.to_s } - SHOWN.fetch(kind.kind, []) + %w[ signing_secret of_no_field ]
      value = ->(name, i) do
        case kind.fields.find { it.name.to_s == name }
        in { as: :url, secret: false } then "https://canary#{i}a:canary#{i}b@example.com/canary#{i}c/in?key=canary#{i}d#canary#{i}e"
        in { as: :email } then "canary#{i}f@example.com"
        else "canary#{i}g"
        end
      end

      destination = kind.new(name: "team")
      log = capture_log do
        destination.config = hidden.index_with { value[it, 12345] }
        destination.save!(validate: false)
        destination.reload.config = hidden.index_with { value[it, 67890] }
        destination.save!(validate: false)
        destination.reload.config = { "of_no_field" => "" }
        destination.save!(validate: false)
        destination.destroy!
        get changes_path(at: "destination")
      end

      changes = Change.where(subject_type: "Destination", subject_id: destination.id)
      assert_equal 4, changes.count
      assert_operator changes.second.aspects.size, :>=, hidden.size, "each says that it changed"
      assert_select ".change", minimum: 4
      assert_no_match(/canary/, changes.map { it.aspects.to_json }.join, kind)
      assert_no_match(/canary/, response.body, kind)
      assert_no_match(/canary/, log, kind)
    end
  end

  test "no secret of a source or a person is in the change log, on its page, in an answer or in postie's log" do
    @source = sources(:github)
    old_token = @source.token

    log = capture_log do
      patch source_signature_check_path(@source), params: { source: { signature_check: "stripe" } }
      patch source_signing_secret_path(@source), params: { source: { signing_secret: "whsec_canary1" } }
      patch source_signing_secret_path(@source), params: { source: { signing_secret: "whsec_canary2" }, keep: "hour" }
      patch source_token_path(@source), params: { keep: "day" }
      patch password_path(users(:two).password_reset_token), params: { user: { password: "canary password", password_confirmation: "canary password" } }
      User.find_or_link_by_oidc(issuer: "https://idp.example.com", subject: "id-of-a-person", email_address: "no-password@example.com", email_verified: true)

      Change.ids.each { post change_undo_path(it) }
      get changes_path
    end

    secrets = /canary|#{old_token}|#{@source.reload.token}/
    assert_select ".change", 6
    assert_no_match Regexp.union(secrets, "id-of-a-person"), Change.all.map { it.aspects.to_json }.join
    assert_no_match secrets, response.body
    assert_no_match secrets, log
    assert_no_match(/example\.com"/, log.lines.grep(/"changes"/).join, "the log of postie has no address of a person")
    assert_match(/INSERT INTO "changes"/, log)
    assert_no_match(/whsec|canary/, Change.connection.select_values("SELECT changes::text FROM changes").join)
  end

  test "a transform and an event stay out of the change log" do
    connection = Connection.create!(source: sources(:github), destination: destinations(:deploys), transform: { "mode" => "javascript", "code" => "return { text: 'canary' }" })
    connection.update!(transform: { "mode" => "javascript", "code" => "return { text: 'canary 2' }" })
    sources(:github).receive(Webhook.new(body: '{"note":"canary"}', headers: { "content-type" => "application/json" }))
    connection.destroy!

    assert_equal 3, Change.count
    assert_no_match(/canary/, Change.all.map { it.aspects.to_json }.join)
  end
end
