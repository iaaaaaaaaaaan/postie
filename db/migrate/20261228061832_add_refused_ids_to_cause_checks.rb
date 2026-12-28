class AddRefusedIdsToCauseChecks < ActiveRecord::Migration[8.1]
  def change
    add_column :cause_checks, :refused_ids, :json, null: false, default: []
  end
end
