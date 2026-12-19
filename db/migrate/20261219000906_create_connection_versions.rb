class CreateConnectionVersions < ActiveRecord::Migration[8.1]
  def up
    create_table :connection_versions do |t|
      t.references :connection, null: false, foreign_key: { on_delete: :cascade }
      t.references :user, foreign_key: { on_delete: :nullify }
      t.string :kind, null: false
      t.jsonb :transform, null: false

      t.datetime :created_at, null: false
    end

    # What each connection sends now is its first version. Nobody knows who wrote it.
    select_values("SELECT DISTINCT type FROM destinations").each do |type|
      execute <<~SQL
        INSERT INTO connection_versions (connection_id, kind, transform, created_at)
        SELECT connections.id, #{quote type.demodulize.underscore}, connections.transform, connections.updated_at
        FROM connections JOIN destinations ON destinations.id = connections.destination_id
        WHERE destinations.type = #{quote type}
      SQL
    end
  end

  def down
    drop_table :connection_versions
  end
end
