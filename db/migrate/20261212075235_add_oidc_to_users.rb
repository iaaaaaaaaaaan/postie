class AddOidcToUsers < ActiveRecord::Migration[8.1]
  def change
    add_column :users, :oidc_issuer, :string
    add_column :users, :oidc_subject, :string
    add_index :users, %i[ oidc_issuer oidc_subject ], unique: true
  end
end
