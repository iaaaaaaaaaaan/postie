require "test_helper"

# No secret gets into the change log, in no way that it changes, and none gets from there into a page or into postie's own
# log. A new kind of destination and a new field are in this test by themselves.
class ChangeSecretsTest < ActionDispatch::IntegrationTest
  setup { sign_in_as users(:one) }

  test "whatever is typed for a destination is in no change and on no page of the log, when it is new, when it changes and when it goes" do
    Destination.kinds.each do |kind|
      typed = kind.fields.map { it.name.to_s } + %w[ signing_secret of_no_field ]
      value = ->(name, i) do
        case kind.fields.find { it.name.to_s == name }
        in { as: :url, secret: false } then "https://canary#{i}a:canary#{i}b@canary#{i}h.example.com/canary#{i}c/in?key=canary#{i}d&canary#{i}k=1#canary#{i}e"
        in { as: :email } then "canary#{i}f@canary#{i}m.example.com"
        else "canary#{i}g"
        end
      end

      destination = kind.new(name: "team")
      log = capture_log do
        destination.config = typed.index_with { value[it, 12345] }
        destination.save!(validate: false)
        destination.reload.config = typed.index_with { value[it, 67890] }
        destination.save!(validate: false)
        destination.reload.config = { "of_no_field" => "" }
        destination.save!(validate: false)
        destination.destroy!
        get changes_path(at: "destination")
      end

      changes = Change.where(subject_type: "Destination", subject_id: destination.id)
      assert_equal 4, changes.count
      assert_operator changes.second.aspects.size, :>=, typed.size, "each says that it changed"
      assert_select ".change", minimum: 4
      assert_no_match(/canary/, changes.map { it.aspects.to_json }.join, kind)
      assert_no_match(/canary/, response.body, kind)
      assert_no_match(/canary/, log, kind)
    end
  end

  test "whatever is typed for a watched URL is in no change and on no page of the log, and an undo brings none of it back" do
    Watch::SignIn::KINDS.each_key do |sign_in|
      typed = ->(i) do
        { url: "http://127.0.0.1:1/canary#{i}?canary#{i}k=1", every: "15", items_path: "canary#{i}i", id_path: "canary#{i}d", sign_in:, **Watch::SignIn::FIELDS.values.flatten.index_with { |name| "canary#{i}-#{name.to_s.dasherize}" } }
      end

      log = capture_log do
        post watches_path, params: { watch: { name: "Releases", **typed[1] } }
        assert_response :redirect, css_select(".field-error").text
        patch watch_path(Watch.last), params: { watch: typed[2] }
        patch watch_path(Watch.last), params: { watch: { items_path: "", id_path: "", sign_in: "none" } }
        Change.ids.each { post change_undo_path(it) }
        get changes_path(at: "source")
      end

      watch = Watch.last
      assert_equal [ "http://127.0.0.1:1/canary2?canary2k=1", nil, nil ], [ watch.url, watch.items_path, watch.id_path ], "no undo of a typed text"
      changes = Change.where(subject: watch.source)
      assert_equal 3, changes.count
      assert_select ".change", minimum: 3
      assert_no_match(/canary/, changes.map { it.aspects.to_json }.join, sign_in)
      assert_no_match(/canary/, response.body, sign_in)
      assert_no_match(/canary/, log, sign_in)

      watch.source.destroy!
      assert_no_match(/canary/, Change.last.aspects.to_json, sign_in)
    end
  end

  # On a page they would be a correction: the key goes to the field that it belongs in.
  test "a key that a person put into the wrong field is gone from every page once it is corrected" do
    key = "7f3a9c1e5b8d2046a1c3e5f7092b4d6f"
    post destinations_path(kind: "http"), params: { destination: { name: "orders", url: "https://api.example.com/in/#{key}", sign_in: "header", header_name: key, header_value: "x-api-key" } }
    destination = Destination.find_by!(name: "orders")
    patch destination_path(destination), params: { destination: { url: "https://api.example.com/in", header_name: "x-api-key", header_value: key } }
    corrected = Change.last

    assert_equal [ [ "Endpoint URL", "at example.com", "at example.com" ], [ "Header name", "saved", "saved" ], [ "Header value", "saved", "saved" ] ],
      corrected.aspects.map { [ it.label, it.was.text, it.is.text ] }
    get changes_path
    assert_select "dd", "changed, at example.com"
    assert_select "dd", text: "changed", count: 2
    assert_select "#change_#{corrected.id} .change-note", /No undo: postie did not keep the old one, because it is long or can have a key in it \(Endpoint URL\)\./

    post change_undo_path(corrected)
    [ changes_path, changes_path(at: destination.change_place), destinations_path, edit_destination_path(destination) ].each do |page|
      get page
      assert_not_includes response.body, key, page
    end
    assert_not_includes Change.all.map { it.attributes.to_json }.join, key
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

  test "the address of a source that gets mail is in no change, on no page of the log and not in postie's log, and its replacement has no undo" do
    post mailboxes_path, params: { source: { name: "Device alerts" } }
    source = Source.find_by!(name: "Device alerts")
    old_token = source.token

    log = capture_log do
      patch source_token_path(source), params: { keep: "day" }
      delete source_retired_credential_path(source, source.retired_credentials.sole)
      Change.ids.each { post change_undo_path(it) }
      get changes_path
    end

    replaced = Change.where(subject: source).second
    assert_equal [ [ "Address", "saved", "saved" ], [ "Old address", "none", "works until" ] ], replaced.aspects.map { [ it.label, it.was.text, it.is.text[/\A\D+(?= )|\A\w+\z/] ] }
    assert_select "#change_#{replaced.id}", /one@example\.com replaced the address of Device alerts.*No undo: postie never keeps an old address, because whoever has it can send mail\./m
    assert_select "#change_#{replaced.id} button", count: 0
    assert_select ".change", /one@example\.com stopped the old address of Device alerts/
    assert_not_equal old_token, source.reload.token

    secrets = /#{old_token}|#{source.token}/i
    pages = [ changes_path, changes_path(at: source.change_place) ].map { get it; response.body }
    get source_path(source)
    assert_includes response.body, source.mail_address, "the page of the source has the address that works"
    assert_no_match secrets, [ *pages, response.body.remove(source.mail_address) ].join
    assert_no_match secrets, Change.all.map { it.aspects.to_json }.join
    assert_no_match secrets, Change.connection.select_values("SELECT changes::text FROM changes").join
    assert_no_match secrets, log
    assert_match(/INSERT INTO "changes"/, log)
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
