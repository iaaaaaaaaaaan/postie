class AddIndexToLostAnswersOfAttempts < ActiveRecord::Migration[8.1]
  def change
    add_index :attempts, :delivery_id, where: "answer_lost", name: "index_attempts_with_lost_answers"
  end
end
