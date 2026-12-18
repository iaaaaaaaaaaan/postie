class AddReadingToEvents < ActiveRecord::Migration[8.1]
  def change
    change_table :events, bulk: true do |t|
      t.string :read_as, null: false, default: "json"
      t.text :raw_body
    end
  end
end
