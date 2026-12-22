class CreateCauses < ActiveRecord::Migration[8.1]
  def change
    create_table :causes do |t|
      t.references :destination, foreign_key: { on_delete: :cascade }, index: false
      t.references :connection, foreign_key: { on_delete: :cascade }, index: false
      t.string :reason, null: false
      t.datetime :since, null: false
      t.datetime :answered_at
      t.datetime :settled_at

      t.timestamps

      t.index %i[ destination_id reason ], unique: true, where: "settled_at IS NULL", name: "index_causes_unsettled_of_destination"
      t.index %i[ connection_id reason ], unique: true, where: "settled_at IS NULL", name: "index_causes_unsettled_of_connection"
      t.index :settled_at
      t.check_constraint "num_nonnulls(destination_id, connection_id) = 1", name: "causes_have_one_place"
    end

    create_table :cause_checks do |t|
      t.references :cause, null: false, foreign_key: { on_delete: :cascade }
      t.references :user, null: false, foreign_key: { on_delete: :cascade }, index: false
      t.references :delivery, foreign_key: { on_delete: :nullify }, index: false
      t.text :error
      t.datetime :ended_at

      t.timestamps

      t.index :cause_id, unique: true, where: "ended_at IS NULL", name: "index_cause_checks_running"
    end
  end
end
