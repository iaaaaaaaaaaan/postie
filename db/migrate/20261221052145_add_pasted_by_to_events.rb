class AddPastedByToEvents < ActiveRecord::Migration[8.1]
  def change
    add_reference :events, :pasted_by, foreign_key: { to_table: :users, on_delete: :nullify }, index: { where: "pasted_by_id IS NOT NULL" }
  end
end
