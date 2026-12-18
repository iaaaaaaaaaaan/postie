class AddArrivalToEvents < ActiveRecord::Migration[8.1]
  def change
    change_table :events, bulk: true do |t|
      t.string :request_method
      t.text :query_string
      t.string :name
      t.string :sender_id
      t.string :signature_check
      t.datetime :refused_at
      t.datetime :stored_at
      t.datetime :answered_at
    end
  end
end
