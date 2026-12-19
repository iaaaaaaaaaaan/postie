class AddCheckOfToRefusedRequests < ActiveRecord::Migration[8.1]
  def change
    add_column :refused_requests, :check_of, :string
  end
end
