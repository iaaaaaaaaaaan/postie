class AddWhatAndLinkToEvents < ActiveRecord::Migration[8.1]
  def change
    add_column :events, :what, :text
    add_column :events, :link, :text
  end
end
