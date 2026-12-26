class RemoveAnswerFromEvents < ActiveRecord::Migration[8.1]
  def change
    remove_column :events, :stored_at, :datetime
    remove_column :events, :answered_at, :datetime
  end
end
