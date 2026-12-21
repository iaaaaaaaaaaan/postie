# A session that does not say how it was made counts as made with a password, as every older one was. With SSO on, that
# ends it, unless it is the owner's.
class AddSignedInWithToSessions < ActiveRecord::Migration[8.1]
  def change
    add_column :sessions, :signed_in_with, :string, null: false, default: "password"
  end
end
