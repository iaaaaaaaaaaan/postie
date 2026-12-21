class AddLineToDestinations < ActiveRecord::Migration[8.1]
  def change
    change_table :destinations, bulk: true do |t|
      t.string :health, null: false, default: "up"
      t.integer :failures, null: false, default: 0
      t.datetime :failing_since
      t.text :last_answer
      t.datetime :next_turn_at
    end
  end
end
