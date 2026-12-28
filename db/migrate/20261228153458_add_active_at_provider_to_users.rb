class AddActiveAtProviderToUsers < ActiveRecord::Migration[8.1]
  def change
    add_column :users, :active_at_provider, :boolean
  end
end
