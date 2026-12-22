# The owner is an account, not a person: the one user outside SSO and SCIM, and the database keeps it to one.
class AddOwnerToUsers < ActiveRecord::Migration[8.1]
  def change
    add_column :users, :owner, :boolean, default: false, null: false
    add_index :users, :owner, unique: true, where: "owner"
  end
end
