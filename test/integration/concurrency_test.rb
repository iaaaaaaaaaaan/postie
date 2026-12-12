require "test_helper"

class ConcurrencyTest < ActionDispatch::IntegrationTest
  self.use_transactional_tests = false

  setup { @user = users(:one) }
  teardown { Session.destroy_all }

  test "a link works once, even for two requests at the same moment" do
    token = @user.password_reset_token
    passwords = [ "first password", "second password" ]

    locations = while_user_is_locked do
      passwords.map do |password|
        start_request :put, password_path(token), user: { password:, password_confirmation: password }
      end
    end

    assert_equal [ new_password_path, new_session_path ], locations.sort
    assert @user.reload.authenticate(passwords[locations.index(new_session_path)])
  end

  {
    "the password is replaced" => -> { @user.update!(password: "a new password") },
    "the user is deactivated" => -> { @user.deactivate }
  }.each do |event, change|
    test "sign-in fails when #{event} before it ends" do
      locations = while_user_is_locked(change) { [ start_sign_in ] }

      assert_equal [ new_session_path ], locations
      assert_empty @user.sessions
    end
  end

  test "a deactivation keeps the time of another that ends while it waits" do
    first = Time.utc(2026, 1, 1)

    while_user_is_locked(-> { @user.update!(deactivated_at: first) }) do
      [ Thread.new { User.find(@user.id).deactivate } ]
    end

    assert_equal first, @user.reload.deactivated_at
  end

  test "sign-in waits for an unrelated change" do
    locations = while_user_is_locked(-> { @user.touch }) { [ start_sign_in ] }

    assert_equal [ root_path ], locations
    assert_equal 1, @user.sessions.count
  end

  { "links" => {}, "finds by the subject" => { oidc_issuer: "https://idp.example.com", oidc_subject: "one" } }.each do |kind, link|
    test "SSO sign-in fails when the user that it #{kind} is deactivated before it ends" do
      @user.update!(link)
      OmniAuth.config.mock_auth[:oidc] = OmniAuth::AuthHash.new(uid: "one", info: { email: @user.email_address, email_verified: true })

      locations = while_user_is_locked(-> { @user.deactivate }) { [ start_request(:get, "/auth/oidc/callback") ] }

      assert_equal [ new_session_path ], locations
      assert_empty @user.sessions
    ensure
      OmniAuth.config.mock_auth[:oidc] = nil
    end
  end

  test "SSO sign-in finds the user that a first sign-in of the same subject links before it ends" do
    OmniAuth.config.mock_auth[:oidc] = OmniAuth::AuthHash.new(uid: "one", info: { email: @user.email_address, email_verified: true })
    link = -> { @user.update!(oidc_issuer: "https://idp.example.com", oidc_subject: "one") }

    locations = while_user_is_locked(link) { [ start_request(:get, "/auth/oidc/callback") ] }

    assert_equal [ root_path ], locations
    assert_equal 1, @user.sessions.count
  ensure
    OmniAuth.config.mock_auth[:oidc] = nil
  end

  test "SSO sign-in fails when a first sign-in of another subject links the user before it ends" do
    OmniAuth.config.mock_auth[:oidc] = OmniAuth::AuthHash.new(uid: "one", info: { email: @user.email_address, email_verified: true })
    link = -> { @user.update!(oidc_issuer: "https://idp.example.com", oidc_subject: "two") }

    locations = while_user_is_locked(link) { [ start_request(:get, "/auth/oidc/callback") ] }

    assert_equal [ new_session_path ], locations
    assert_empty @user.sessions
    assert_equal "two", @user.reload.oidc_subject
  ensure
    OmniAuth.config.mock_auth[:oidc] = nil
  end

  test "SCIM creates a user once, even for two requests at the same moment" do
    Rails.configuration.x.scim.token = "a-scim-token"
    requests = []

    # Each request finds no user with the address, then waits to insert one.
    User.transaction do
      User.lease_connection.execute "LOCK TABLE users IN SHARE ROW EXCLUSIVE MODE"
      requests = 2.times.map { start_scim_create "same@example.com" }
      wait_until_blocked requests.size
    end

    assert_equal [ 201, 409 ], requests.map(&:value).sort
    assert_equal 1, User.where(email_address: "same@example.com").count
  ensure
    Rails.configuration.x.scim.token = nil
    User.where(email_address: "same@example.com").delete_all
  end

  private
    # Starts the requests that the block returns. When all of them wait for the user, makes the change and lets them go on.
    def while_user_is_locked(change = -> { })
      requests = []

      @user.with_lock do
        requests = yield
        wait_until_blocked requests.size
        instance_exec(&change)
      end

      requests.map(&:value)
    end

    def start_sign_in
      start_request :post, session_path, email_address: @user.email_address, password: "password"
    end

    def start_scim_create(email_address)
      client = open_session
      Thread.new do
        client.post scim_users_path, params: { userName: email_address }.to_json,
          headers: { "Authorization" => "Bearer a-scim-token", "Content-Type" => "application/scim+json" }
        client.response.status
      end
    end

    def start_request(method, path, **params)
      browser = open_session
      Thread.new do
        browser.process method, path, params: params
        URI(browser.response.location).path
      end
    end

    def wait_until_blocked(count)
      Timeout.timeout(5) do
        sleep 0.01 until User.uncached { blocked_connections } == count
      end
    end

    def blocked_connections
      User.lease_connection.select_value(<<~SQL)
        SELECT count(DISTINCT pid) FROM pg_locks WHERE NOT granted AND pid IN (
          SELECT pid FROM pg_locks JOIN pg_database ON pg_database.oid = database WHERE datname = current_database()
        )
      SQL
    end
end
