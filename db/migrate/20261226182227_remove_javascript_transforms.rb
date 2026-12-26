# A message is made in steps. A connection whose message is JavaScript goes, with its deliveries, and so does each earlier
# version in JavaScript of a connection that stays.
class RemoveJavascriptTransforms < ActiveRecord::Migration[8.1]
  def up
    execute "DELETE FROM connections WHERE transform->>'mode' = 'javascript'"
    execute "DELETE FROM connection_versions WHERE transform->>'mode' = 'javascript'"
    execute "UPDATE connections SET transform = transform - 'mode'"
    execute "UPDATE connection_versions SET transform = transform - 'mode'"
  end

  def down
    raise ActiveRecord::IrreversibleMigration
  end
end
