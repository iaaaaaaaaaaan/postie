require "test_helper"

class RetiredCredentialTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  setup { @source = sources(:github) }

  test "an old URL works until its time, and an event says that it came by it" do
    old_token = @source.token
    @source.replace_token(keep: 1.hour)
    old_url = @source.retired_credentials.sole

    assert_equal [ @source, nil ], Source.at(@source.token)
    travel 59.minutes do
      assert_equal [ @source, old_url ], Source.at(old_token)
      event = @source.receive(Webhook.new(body: "{}", old_url_id: old_url.id))
      @source.receive(Webhook.new(body: "{}"))
      assert_equal [ event ], old_url.events
    end
    travel(61.minutes) { assert_equal [ nil, nil ], Source.at(old_token) }
  end

  test "an old URL is still used for an hour after the last event that came by it" do
    freeze_time
    @source.replace_token(keep: 7.days)
    old_url = @source.retired_credentials.sole
    assert_equal [ [ 0, nil ], false ], [ old_url.uses, old_url.still_used? ]

    2.times { @source.receive(Webhook.new(body: "{}", old_url_id: old_url.id)) }
    @source.receive(Webhook.new(body: "{}"))
    came = Time.current
    travel 1.hour - 1.second
    assert_equal [ [ 2, came ], true ], RetiredCredential.find(old_url.id).then { [ it.uses, it.still_used? ] }

    travel 1.second
    assert_not RetiredCredential.find(old_url.id).still_used?
  end

  test "an old URL stops at once when nobody keeps it" do
    old_token = @source.token

    @source.replace_token

    assert_equal [ nil, nil ], Source.at(old_token)
    assert_not_equal old_token, @source.reload.token
  end

  test "several old URLs work until their own times" do
    tokens = [ 7.days, 1.hour ].map { |keep| @source.token.tap { @source.replace_token(keep:) } }

    assert_equal [ @source, @source ], tokens.map { Source.at(it).first }
    travel(2.hours) { assert_equal [ @source, nil ], tokens.map { Source.at(it).first } }
  end

  test "a webhook that is signed with the old secret passes until its time, and the event says so" do
    @source.update!(signature_check: "github")
    old_secret = @source.signing_secret
    assert @source.remake_signing_secret(keep: 1.hour)
    retired = @source.retired_credentials.sole
    assert_not_equal old_secret, @source.signing_secret

    assert_nil @source.receive(signed_with(@source.signing_secret)).old_secret_id
    travel 59.minutes do
      assert_equal [ retired.id, "github" ], @source.receive(signed_with(old_secret)).values_at(:old_secret_id, :signature_check)
      assert_equal 401, @source.receive(signed_with("another")).status
    end
    travel(61.minutes) { assert_equal 401, @source.receive(signed_with(old_secret)).status }
  end

  test "the sender has the secret that postie made once it signed with it, until postie makes another one, whatever becomes of the old one" do
    @source.update!(signature_check: "github")
    has = -> { @source.sender_has_secret? }
    signs = ->(secret) do
      travel 1.minute
      @source.receive signed_with(secret)
    end

    assert_not has.call
    signs.call(old_secret = @source.signing_secret)
    assert has.call
    @source.receive(@source.sample(@source.sender))
    assert has.call

    @source.remake_signing_secret(keep: 1.day)
    travel 1.minute
    @source.receive(@source.sample(@source.sender))
    @source.paste('{"a":1}', by: users(:one))
    assert_not has.call, "postie signs a sample and a paste itself."
    signs.call(old_secret)
    assert_not has.call, "It still signs with the old one."
    @source.retired_credentials.sole.destroy!
    assert_not has.call
    signs.call(@source.signing_secret)
    assert has.call

    @source.remake_signing_secret
    assert_not has.call, "The old one stopped at once."
    @source.update!(name: "GitHub main")
    signs.call(@source.signing_secret)
    @source.update!(name: "GitHub")
    assert has.call
  end

  test "the sender's secret can overlap too, and the same one again changes nothing" do
    @source.update!(signature_check: "stripe")
    assert @source.paste_signing_secret("whsec_old", keep: 1.day)
    assert_empty @source.retired_credentials

    assert @source.paste_signing_secret("whsec_old", keep: 1.day)
    assert_empty @source.retired_credentials

    assert_not @source.paste_signing_secret(" ", keep: 1.day)
    assert_empty @source.retired_credentials

    assert @source.reload.paste_signing_secret("whsec_new", keep: 1.day)
    assert_equal "whsec_old", @source.retired_credentials.sole.signing_secret
    assert_not @source.remake_signing_secret
  end

  test "a request that was refused before the secret changed can pass with the old one, until that stops" do
    @source.update!(signature_check: "stripe")
    @source.paste_signing_secret("whsec_wrong")
    webhook = Webhook.new(headers: { "stripe-signature" => Source::Kind.find("stripe").signature.write("{}", secret: "whsec_right") }, body: "{}")
    @source.receive(webhook)
    refused = @source.refused_requests.sole

    @source.paste_signing_secret("whsec_right")
    @source.paste_signing_secret("whsec_new", keep: 1.day)
    assert refused.reload.passes

    @source.retired_credentials.sole.destroy!
    assert_not refused.reload.passes
  end

  test "a job drops an old secret when its time is over, so that no request counts as passing with it any longer" do
    @source.update!(signature_check: "stripe")
    @source.paste_signing_secret("whsec_wrong")
    @source.receive(Webhook.new(headers: { "stripe-signature" => Source::Kind.find("stripe").signature.write("{}", secret: "whsec_right") }, body: "{}"))
    @source.paste_signing_secret("whsec_right")

    assert_enqueued_with(job: ExpireRetiredCredentialsJob, at: 1.hour.from_now) { freeze_time { @source.paste_signing_secret("whsec_new", keep: 1.hour) } }
    assert_equal 1, @source.refused_requests.passing.count

    travel 1.hour + 1.second
    perform_enqueued_jobs only: ExpireRetiredCredentialsJob
    assert_empty @source.refused_requests.passing
    assert_equal 0, @source.let_in_refused_requests
  end

  test "another check drops the old secrets, and no old URL" do
    @source.update!(signature_check: "github")
    @source.remake_signing_secret(keep: 1.day)
    @source.replace_token(keep: 1.day)

    @source.update!(signature_check: "generic")

    assert_equal [ "URL" ], @source.retired_credentials.map(&:thing)
  end

  test "what is past its time leaves the database, with its secret" do
    @source.replace_token(keep: 1.hour)
    @source.replace_token(keep: 1.day)

    travel(2.hours) { RetiredCredential.expire }

    assert_equal 1, @source.retired_credentials.count
  end

  test "the database has no old URL and no old secret that anyone can read" do
    @source.update!(signature_check: "github")
    secrets = [ @source.token, @source.signing_secret ]
    @source.replace_token(keep: 1.day)
    @source.remake_signing_secret(keep: 1.day)

    rows = RetiredCredential.lease_connection.select_rows("SELECT * FROM retired_credentials").to_s
    secrets.each { |secret| assert_not_includes rows, secret }
  end

  private
    def signed_with(secret)
      Webhook.new(headers: { "x-hub-signature-256" => Source::Kind.find("github").signature.write("{}", secret:) }, body: "{}")
    end
end
