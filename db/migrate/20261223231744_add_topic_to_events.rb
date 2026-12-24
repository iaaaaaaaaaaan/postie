class AddTopicToEvents < ActiveRecord::Migration[8.1]
  def change
    add_column :events, :topic, :string
    add_index :events, %i[ source_id topic id ]
  end
end
