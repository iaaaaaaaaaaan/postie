class RemoveEightSenders < ActiveRecord::Migration[8.1]
  GONE = "('stripe', 'shopify', 'trello', 'dropbox', 'meta', 'asana', 'twilio', 'uptime')"

  def up
    execute "DELETE FROM sources WHERE kind IN #{GONE} OR signature_check IN #{GONE}" # and with them their events and connections
    # A source that had another sender before.
    execute "DELETE FROM url_checks WHERE kind IN #{GONE}"
    execute "UPDATE refused_requests SET check_of = NULL WHERE check_of IN #{GONE}"
    execute "UPDATE events SET signature_check = NULL WHERE signature_check IN #{GONE}"

    remove_column :events, :answer_status
    remove_column :refused_requests, :url
  end

  def down
    raise ActiveRecord::IrreversibleMigration
  end
end
