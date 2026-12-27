class CreateTables < ActiveRecord::Migration[8.1]
  # A column that can be large stands last in its table, because SQLite reads through it to those behind it.
  def change
    create_table :attempts do |t|
      t.bigint :delivery_id, null: false
      t.datetime :sent_at, null: false
      t.integer :duration, null: false
      t.integer :response_code
      t.text :error
      t.timestamps
      t.string :request_line
      t.json :request_headers
      t.bigint :destination_id
      t.text :request_body, null: false
      t.text :response_body
      t.index :delivery_id
      t.foreign_key :deliveries, on_delete: :cascade
    end

    create_table :cause_checks do |t|
      t.bigint :cause_id, null: false
      t.bigint :user_id, null: false
      t.bigint :delivery_id
      t.text :error
      t.datetime :ended_at
      t.timestamps
      t.index :cause_id
      t.index :cause_id, name: "index_cause_checks_running", unique: true, where: "ended_at IS NULL"
      t.foreign_key :causes, on_delete: :cascade
      t.foreign_key :deliveries, on_delete: :nullify
      t.foreign_key :users, on_delete: :cascade
    end

    create_table :causes do |t|
      t.bigint :destination_id
      t.bigint :connection_id
      t.string :reason, null: false
      t.datetime :since, null: false
      t.datetime :answered_at
      t.datetime :settled_at
      t.timestamps
      t.index %i[ connection_id reason ],
        name: "index_causes_unsettled_of_connection", unique: true, where: "settled_at IS NULL"
      t.index %i[ destination_id reason ],
        name: "index_causes_unsettled_of_destination", unique: true, where: "settled_at IS NULL"
      t.index :settled_at
      t.check_constraint "(destination_id IS NULL) <> (connection_id IS NULL)", name: "causes_have_one_place"
      t.foreign_key :connections, on_delete: :cascade
      t.foreign_key :destinations, on_delete: :cascade
    end

    create_table :changes do |t|
      t.string :subject_type, null: false
      t.bigint :subject_id, null: false
      t.string :subject_name, null: false
      t.string :action, null: false
      t.text :aspects
      t.json :places, null: false
      t.bigint :actor_id
      t.string :actor_name, null: false
      t.bigint :undoes_id
      t.datetime :deletes_at
      t.timestamps
      t.index :created_at
      t.index :deletes_at, where: "deletes_at IS NOT NULL"
      t.index %i[ subject_type subject_id ]
      t.index :undoes_id, unique: true
    end

    create_table :connection_versions do |t|
      t.bigint :connection_id, null: false
      t.bigint :user_id
      t.string :kind, null: false
      t.json :transform, null: false
      t.datetime :created_at, null: false
      t.index :connection_id
      t.index :user_id
      t.foreign_key :connections, on_delete: :cascade
      t.foreign_key :users, on_delete: :nullify
    end

    create_table :connections do |t|
      t.bigint :source_id, null: false
      t.bigint :destination_id, null: false
      t.timestamps
      t.json :transform, null: false
      t.datetime :paused_at
      t.index :destination_id
      t.index :source_id
      t.foreign_key :destinations, on_delete: :cascade
      t.foreign_key :sources, on_delete: :cascade
    end

    create_table :deliveries do |t|
      t.bigint :event_id, null: false
      t.bigint :connection_id, null: false
      t.string :status, default: "pending", null: false
      t.text :last_error
      t.datetime :delivered_at
      t.timestamps
      t.datetime :next_attempt_at, null: false
      t.datetime :claimed_until
      t.datetime :give_up_at, null: false
      t.bigint :cause_id
      t.bigint :resend_of_id
      t.datetime :resent_at
      t.bigint :resent_by_id
      t.datetime :dismissed_at
      t.bigint :dismissed_by_id
      t.text :skip_reason
      t.bigint :destination_id
      t.json :fields_found
      t.index %i[ cause_id status id ], where: "cause_id IS NOT NULL"
      t.index %i[ connection_id id ], name: "index_deliveries_in_line", where: "status = 'pending'"
      t.index %i[ connection_id status created_at event_id ],
        name: "index_deliveries_on_connection_id_and_status_and_created_at"
      t.index :created_at
      t.index %i[ event_id connection_id ], unique: true, where: "resend_of_id IS NULL"
      t.index %i[ event_id connection_id status ]
      t.index :event_id,
        name: "index_deliveries_on_event_id_unless_settled", where: "status = 'pending' OR status = 'failed'"
      t.index :next_attempt_at, where: "status = 'pending'"
      t.index :resend_of_id, unique: true, where: "resend_of_id IS NOT NULL"
      t.foreign_key :causes, on_delete: :nullify
      t.foreign_key :connections, on_delete: :cascade
      t.foreign_key :deliveries, column: :resend_of_id, on_delete: :cascade
      t.foreign_key :events, on_delete: :cascade
      t.foreign_key :users, column: :dismissed_by_id, on_delete: :nullify
      t.foreign_key :users, column: :resent_by_id, on_delete: :nullify
    end

    create_table :destinations do |t|
      t.string :type, null: false
      t.string :name, null: false
      t.text :config, null: false
      t.timestamps
      t.string :health, default: "up", null: false
      t.integer :failures, default: 0, null: false
      t.datetime :failing_since
      t.text :last_answer
      t.datetime :next_turn_at
    end

    create_table :events do |t|
      t.bigint :source_id, null: false
      t.json :headers, null: false
      t.timestamps
      t.string :request_method
      t.text :query_string
      t.string :name
      t.string :sender_id
      t.string :signature_check
      t.datetime :refused_at
      t.string :read_as, default: "json", null: false
      t.bigint :repeat_of_id
      t.datetime :sent_anyway_at
      t.bigint :old_url_id
      t.bigint :old_secret_id
      t.bigint :pasted_by_id
      t.string :topic
      t.text :what
      t.text :link
      t.text :body, null: false
      t.text :raw_body
      t.index :created_at
      t.index :old_secret_id, where: "old_secret_id IS NOT NULL"
      t.index :old_url_id, where: "old_url_id IS NOT NULL"
      t.index :pasted_by_id, where: "pasted_by_id IS NOT NULL"
      t.index %i[ source_id id ]
      t.index %i[ source_id sender_id ], where: "sender_id IS NOT NULL"
      t.index %i[ source_id topic id ]
      t.foreign_key :sources, on_delete: :cascade
      t.foreign_key :users, column: :pasted_by_id, on_delete: :nullify
    end

    create_table :lost_fields do |t|
      t.bigint :connection_id, null: false
      t.string :path, null: false
      t.json :topics, default: [], null: false
      t.datetime :since, null: false
      t.datetime :closed_at
      t.timestamps
      t.index %i[ connection_id path ], unique: true
      t.foreign_key :connections, on_delete: :cascade
    end

    create_table :refused_requests do |t|
      t.bigint :source_id, null: false
      t.integer :status, null: false
      t.string :reason, null: false
      t.boolean :passes, null: false
      t.string :request_method, null: false
      t.text :query_string, null: false
      t.json :headers, null: false
      t.bigint :size, null: false
      t.timestamps
      t.bigint :old_url_id
      t.string :check_of
      t.binary :body
      t.index :source_id
      t.foreign_key :sources, on_delete: :cascade
    end

    create_table :retired_credentials do |t|
      t.bigint :source_id, null: false
      t.string :token
      t.text :signing_secret
      t.datetime :works_until, null: false
      t.timestamps
      t.index :source_id
      t.index :token, unique: true
      t.check_constraint "(token IS NULL) <> (signing_secret IS NULL)", name: "retired_credentials_is_one"
      t.foreign_key :sources, on_delete: :cascade
    end

    create_table :sessions, id: :string do |t|
      t.bigint :user_id, null: false
      t.string :ip_address
      t.string :user_agent
      t.timestamps
      t.string :signed_in_with, default: "password", null: false
      t.index :user_id
      t.foreign_key :users
    end

    create_table :sources do |t|
      t.string :name, null: false
      t.string :token, null: false
      t.timestamps
      t.string :kind
      t.string :signature_check
      t.text :signing_secret
      t.boolean :signing_secret_made, default: false, null: false
      t.index :token, unique: true
    end

    create_table :url_checks do |t|
      t.bigint :source_id, null: false
      t.string :kind, null: false
      t.string :request_method, null: false
      t.integer :status, null: false
      t.boolean :passed, null: false
      t.string :note, null: false
      t.text :confirm_url
      t.timestamps
      t.index :source_id
      t.foreign_key :sources, on_delete: :cascade
    end

    create_table :users do |t|
      t.string :email_address, null: false
      t.string :password_digest
      t.datetime :deactivated_at
      t.timestamps
      t.string :oidc_issuer
      t.string :oidc_subject
      t.boolean :owner, default: false, null: false
      t.string :full_name
      t.index :email_address, unique: true
      t.index %i[ oidc_issuer oidc_subject ], unique: true
      t.index :owner, unique: true, where: "owner"
    end
  end
end
