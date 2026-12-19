class AddUrlToRefusedRequests < ActiveRecord::Migration[8.1]
  def change
    add_column :refused_requests, :url, :text
  end
end
