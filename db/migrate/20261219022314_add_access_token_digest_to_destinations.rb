class AddAccessTokenDigestToDestinations < ActiveRecord::Migration[8.1]
  def change
    add_column :destinations, :access_token_digest, :string
    add_index :destinations, :access_token_digest, unique: true
  end
end
