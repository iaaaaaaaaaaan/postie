require "test_helper"
require Rails.root.join("db/migrate/20261221150757_add_owner_to_users")

class AddOwnerToUsersTest < ActiveSupport::TestCase
  ISSUER = "https://idp.example.com"

  teardown { User.reset_column_information }

  test "the oldest active user becomes the owner, and its person signs in with SSO again once the owner has its own address" do
    migrate :down
    person, other = User.active.order(:id).first(2)
    person.update_columns(oidc_issuer: ISSUER, oidc_subject: "ada")
    other.update_columns(oidc_issuer: ISSUER, oidc_subject: "grace")

    migrate :up
    owner = User.find_by!(owner: true)
    assert_equal [ person.id, nil, nil ], owner.values_at(:id, :oidc_issuer, :oidc_subject)
    assert_equal [ ISSUER, "grace" ], other.reload.values_at(:oidc_issuer, :oidc_subject)

    email_address = owner.email_address
    owner.update!(email_address: "postie-owner@example.com")
    added = User.create!(email_address:)

    assert_equal added, User.find_or_link_by_oidc(issuer: ISSUER, subject: "ada", email_address:, email_verified: true)
  end

  private
    # In the test's transaction, which puts the column back. Statements that the connection prepared with the other
    # columns go, as they would fail in a later test.
    def migrate(direction)
      ActiveRecord::Migration.suppress_messages { AddOwnerToUsers.new.migrate(direction) }
      User.lease_connection.clear_cache!
      User.reset_column_information
    end
end
