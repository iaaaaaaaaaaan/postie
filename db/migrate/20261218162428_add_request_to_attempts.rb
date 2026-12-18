class AddRequestToAttempts < ActiveRecord::Migration[8.1]
  def change
    add_column :attempts, :request_line, :string
    add_column :attempts, :request_headers, :jsonb
  end
end
