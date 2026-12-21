# The owner is an account, not a person: the one user outside SSO and SCIM, and the database keeps it to one. In a
# postie that has users, the oldest active one becomes it, the user that the first start made, and leaves SSO.
class AddOwnerToUsers < ActiveRecord::Migration[8.1]
  def change
    add_column :users, :owner, :boolean, default: false, null: false
    add_index :users, :owner, unique: true, where: "owner"

    up_only do
      execute <<~SQL
        UPDATE users SET owner = true, oidc_issuer = NULL, oidc_subject = NULL
        WHERE id = (SELECT min(id) FROM users WHERE deactivated_at IS NULL)
      SQL
    end
  end
end
