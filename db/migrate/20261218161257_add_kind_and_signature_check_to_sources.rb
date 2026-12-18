class AddKindAndSignatureCheckToSources < ActiveRecord::Migration[8.1]
  def change
    change_table :sources, bulk: true do |t|
      t.string :kind
      t.string :signature_check
      t.text :signing_secret
      t.boolean :signing_secret_made, null: false, default: false
    end

    up_only do
      execute "UPDATE sources SET kind = 'generic'"
    end
  end
end
