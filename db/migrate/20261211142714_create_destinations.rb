class CreateDestinations < ActiveRecord::Migration[8.1]
  def change
    create_table :destinations do |t|
      t.string :type, null: false
      t.string :name, null: false
      t.text :config, null: false

      t.timestamps
    end
  end
end
