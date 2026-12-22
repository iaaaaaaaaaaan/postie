require "test_helper"

class UserTest < ActiveSupport::TestCase
  test "downcases and strips email_address" do
    user = User.new(email_address: " DOWNCASED@EXAMPLE.COM ")
    assert_equal("downcased@example.com", user.email_address)
  end

  test "a user without a password is valid" do
    assert User.new(email_address: "new@example.com").valid?
  end

  [ nil, "", "new", "new@example.com\nother@example.com" ].each do |email_address|
    test "the email address #{email_address.inspect} has one error" do
      user = User.new(email_address:)

      assert user.invalid?
      assert_equal [ "Email address is invalid" ], user.errors.full_messages
    end
  end

  test "an email address belongs to one user, whatever its case" do
    user = User.new(email_address: users(:deactivated).email_address.upcase)

    assert user.invalid?
    assert user.errors.of_kind?(:email_address, :taken)
  end

  test "a password has from 12 characters to 72 bytes" do
    { "a" * 11 => :too_short, "a" * 73 => :password_too_long, "é" * 37 => :password_too_long }.each do |password, error|
      user = User.new(email_address: "new@example.com", password:)

      assert user.invalid?, password
      assert user.errors.of_kind?(:password, error), password
    end

    [ "a" * 12, "a" * 72, "é" * 36 ].each do |password|
      assert User.new(email_address: "new@example.com", password:).valid?, password
    end
  end

  test "create_owner makes one owner, however often it runs" do
    User.destroy_all

    User.create_owner(email_address: "first@example.com", password: "first password")
    User.create_owner(email_address: "second@example.com", password: "second password")

    assert_equal [ [ "first@example.com", true ] ], User.pluck(:email_address, :owner)
    assert User.first.authenticate("first password")
  end

  test "create_owner makes the owner when users exist and none of them is the owner" do
    User.update_all(owner: false)

    assert_difference -> { User.count } do
      User.create_owner(email_address: "owner@example.com", password: "first password")
    end
    assert_equal [ "owner@example.com" ], User.where(owner: true).pluck(:email_address)
  end

  [ [ "first@example.com", "" ], [ "first@example.com", nil ], [ "first", "first password" ], [ "Two@example.com", "first password" ] ].each do |email_address, password|
    test "create_owner refuses the email address #{email_address.inspect} with the password #{password.inspect}" do
      User.update_all(owner: false)

      assert_no_difference -> { User.count } do
        assert_raises(ActiveRecord::RecordInvalid) { User.create_owner(email_address:, password:) }
      end
      assert_not User.exists?(owner: true)
    end
  end

  test "a password reset token lasts as long as password_reset_token_expires_in says" do
    user = users(:one)
    token = user.password_reset_token

    travel user.password_reset_token_expires_in - 1.second
    assert_equal user, User.find_by_password_reset_token(token)

    travel 2.seconds
    assert_nil User.find_by_password_reset_token(token)
  end

  test "deactivate and reactivate" do
    user = users(:two)
    user.sessions.create!
    other_session = users(:one).sessions.create!

    user.deactivate
    assert_not_includes User.active, user
    assert_equal [ other_session ], Session.all

    user.reactivate
    assert_includes User.active, user
    assert_equal [ other_session ], Session.all
  end

  test "a person comes, changes address, and goes and comes back as the identity provider asks, and the owner is no person" do
    user = User.new
    user.provision(email_address: "ada@example.com", active: false)
    assert_equal [ "ada@example.com", true ], [ user.reload.email_address, user.deactivated_at? ]

    user.provision(email_address: "lovelace@example.com")
    assert_equal [ "lovelace@example.com", true ], [ user.reload.email_address, user.deactivated_at? ]

    user.provision(active: true)
    assert_equal [ "lovelace@example.com", false ], [ user.reload.email_address, user.deactivated_at? ]
    assert_equal User.where.not(id: users(:one)).ids.sort, User.people.ids.sort
  end

  test "the owner is never deactivated, and a second owner is never made" do
    owner = users(:one)

    assert_raises(ActiveRecord::RecordInvalid) { owner.deactivate }
    assert_not owner.reload.deactivated_at?
    assert_raises(ActiveRecord::RecordNotUnique) { users(:two).update!(owner: true) }
  end

  test "under SSO is everyone but the owner, while SSO is on" do
    assert_equal [ false, true ], [ users(:one), users(:two) ].map(&:under_sso?)
    assert_equal [ false, false ], without_sso { [ users(:one), users(:two) ].map(&:under_sso?) }
  end

  test "with SSO on, everyone but the owner signs in with SSO, unless another issuer linked them, with it off, by a password or a link that sets one, and a deactivated user in no way" do
    users(:no_password).update!(oidc_issuer: "https://old-idp.example.com", oidc_subject: "alan")
    users(:two).update!(oidc_issuer: Rails.configuration.x.oidc.issuer, oidc_subject: "grace")
    people = users(:one, :two, :no_password, :deactivated)

    assert_equal [ :password, :sso, nil, nil ], people.map(&:sign_in_way)
    users(:two).update_columns(oidc_issuer: "https://old-idp.example.com")
    assert_nil users(:two).sign_in_way, "a password does not help under SSO"
    assert_equal [ :password, :password, :password_link, nil ], without_sso { people.map(&:sign_in_way) }
  end

  test "deactivating again keeps the time of the first deactivation" do
    user = users(:deactivated)

    assert_no_changes -> { user.reload.updated_at } do
      user.deactivate
    end
    assert_equal Time.utc(2026, 1, 1), user.deactivated_at
  end
end
