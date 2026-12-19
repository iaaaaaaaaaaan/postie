# Without foreign keys: a change outlives what it is about and who made it, and takes no lock on either.
class CreateChanges < ActiveRecord::Migration[8.1]
  def change
    create_table :changes do |t|
      t.string :subject_type, null: false
      t.bigint :subject_id, null: false
      t.string :subject_name, null: false
      t.string :action, null: false
      t.text :aspects
      t.string :places, null: false, array: true
      t.bigint :actor_id
      t.string :actor_name, null: false
      t.bigint :undoes_id
      t.datetime :deletes_at

      t.timestamps

      t.index :created_at
      t.index %i[ subject_type subject_id ]
      t.index :places, using: :gin
      t.index :undoes_id, unique: true
      t.index :deletes_at, where: "deletes_at IS NOT NULL"
    end
  end
end
