class AddRepeatToEvents < ActiveRecord::Migration[8.1]
  def change
    change_table :events, bulk: true do |t|
      # No foreign key: a repeat says which event it repeats after that event is gone.
      t.bigint :repeat_of_id
      t.datetime :sent_anyway_at
      t.index %i[ source_id sender_id ], where: "sender_id IS NOT NULL"
    end
  end
end
