class AddAnswerStatusToEvents < ActiveRecord::Migration[8.1]
  def change
    add_column :events, :answer_status, :integer, null: false, default: 202
  end
end
