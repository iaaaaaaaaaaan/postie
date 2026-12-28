class CreateTables < ActiveRecord::Migration[8.1]
  FROM_BEFORE = <<~TEXT
    This database is from before postie's first release, and postie cannot upgrade it.
    In development, bin/setup --reset deletes it and makes a new one.
    With Docker, start postie with an empty volume.
  TEXT

  # A column that can be large stands last in its table, because SQLite reads through it to those behind it.
  #
  # Rails copies a table to change a column, a constraint or a foreign key, and drops the old one. All rows that cascade
  # from it go with that. This SQL keeps them: ALTER TABLE … RENAME COLUMN, DROP COLUMN, ADD COLUMN … REFERENCES,
  # ALTER COLUMN … SET NOT NULL, ALTER COLUMN … DROP NOT NULL, or ADD CONSTRAINT … CHECK.
  def change
    up_only { abort FROM_BEFORE if connection.table_exists?(:sources) }

    create_table :users do |t|
      t.string :email_address, null: false
      t.string :full_name
      t.string :password_digest
      t.string :oidc_issuer
      t.string :oidc_subject
      t.boolean :owner, null: false, default: false
      t.datetime :deactivated_at
      t.timestamps

      t.index :email_address, unique: true
      t.index %i[ oidc_issuer oidc_subject ], unique: true
      t.index :owner, unique: true, where: "owner"
    end

    create_table :sessions, id: :string do |t|
      t.references :user, null: false, foreign_key: true
      t.string :signed_in_with, null: false, default: "password"
      t.string :ip_address
      t.string :user_agent
      t.timestamps
    end

    create_table :projects do |t|
      t.string :name, null: false
      t.timestamps
    end

    create_table :memberships do |t|
      t.references :project, null: false, foreign_key: { on_delete: :restrict }
      t.references :user, null: false, index: false, foreign_key: { on_delete: :cascade }
      t.boolean :admin, null: false, default: false
      t.timestamps

      t.index %i[ user_id project_id ], unique: true
    end

    create_table :sources do |t|
      t.references :project, null: false, index: false, foreign_key: { on_delete: :restrict }
      t.string :name, null: false
      t.string :kind
      t.string :token, null: false
      t.string :signature_check
      t.text :signing_secret
      t.datetime :signing_secret_made_at
      t.datetime :deletes_at
      t.timestamps

      t.index %i[ project_id id ], unique: true
      t.index :token, unique: true
    end

    create_table :retired_credentials do |t|
      t.references :source, null: false, foreign_key: { on_delete: :cascade }
      t.string :token
      t.text :signing_secret
      t.datetime :works_until, null: false
      t.timestamps

      t.index :token, unique: true
      t.check_constraint "(token IS NULL) <> (signing_secret IS NULL)", name: "retired_credentials_is_one"
    end

    create_table :url_checks do |t|
      t.references :source, null: false, foreign_key: { on_delete: :cascade }
      t.string :kind, null: false
      t.string :request_method, null: false
      t.integer :status, null: false
      t.boolean :passed, null: false
      t.string :note, null: false
      t.text :confirm_url
      t.timestamps
    end

    create_table :refused_requests do |t|
      t.references :source, null: false, foreign_key: { on_delete: :cascade }
      t.integer :status, null: false
      t.string :reason, null: false
      t.boolean :passes, null: false
      t.string :check_of
      t.bigint :old_url_id
      t.bigint :size, null: false
      t.timestamps
      t.string :request_method, null: false
      t.text :query_string, null: false
      t.json :headers, null: false
      t.binary :body
    end

    create_table :destinations do |t|
      t.references :project, null: false, index: false, foreign_key: { on_delete: :restrict }
      t.string :type, null: false
      t.string :name, null: false
      t.string :health, null: false, default: "up"
      t.integer :failures, null: false, default: 0
      t.datetime :failing_since
      t.datetime :next_turn_at
      t.datetime :deletes_at
      t.timestamps
      t.text :config, null: false
      t.text :last_answer

      t.index %i[ project_id id ], unique: true
    end

    create_table :connections do |t|
      t.references :project, null: false, index: false
      t.references :source, null: false
      t.references :destination, null: false
      t.datetime :paused_at
      t.datetime :deletes_at
      t.timestamps
      t.json :transform, null: false

      t.foreign_key :sources,
        column: %i[ project_id source_id ], primary_key: %i[ project_id id ], on_delete: :cascade
      t.foreign_key :destinations,
        column: %i[ project_id destination_id ], primary_key: %i[ project_id id ], on_delete: :cascade
    end

    create_table :connection_versions do |t|
      t.references :connection, null: false, foreign_key: { on_delete: :cascade }
      t.references :user, index: false, foreign_key: { on_delete: :nullify }
      t.string :kind, null: false
      t.datetime :created_at, null: false
      t.json :transform, null: false
    end

    create_table :lost_fields do |t|
      t.references :connection, null: false, index: false, foreign_key: { on_delete: :cascade }
      t.string :path, null: false
      t.datetime :since, null: false
      t.datetime :closed_at
      t.timestamps
      t.json :topics, null: false, default: []

      t.index %i[ connection_id path ], unique: true
    end

    create_table :events do |t|
      t.references :source, null: false, index: false, foreign_key: { on_delete: :cascade }
      t.string :name
      t.string :topic
      t.string :sender_id
      t.bigint :repeat_of_id
      t.string :signature_check
      t.bigint :old_url_id
      t.bigint :old_secret_id
      t.references :pasted_by, index: false, foreign_key: { to_table: :users, on_delete: :nullify }
      t.datetime :refused_at
      t.datetime :sent_at
      t.string :read_as, null: false, default: "json"
      t.timestamps
      t.text :what
      t.text :link
      t.text :query_string
      t.json :headers, null: false
      t.text :body, null: false
      t.text :raw_body

      t.index :created_at
      t.index :old_secret_id, where: "old_secret_id IS NOT NULL"
      t.index :old_url_id, where: "old_url_id IS NOT NULL"
      t.index %i[ source_id id ]
      t.index %i[ source_id sender_id ], where: "sender_id IS NOT NULL"
      t.index %i[ source_id topic id ]
    end

    create_table :drafts do |t|
      t.references :project, null: false, foreign_key: { on_delete: :restrict }
      t.references :user, null: false, index: false, foreign_key: { on_delete: :cascade }
      t.references :connection, foreign_key: { on_delete: :cascade }
      t.references :source, foreign_key: { on_delete: :nullify }
      t.references :destination, foreign_key: { on_delete: :nullify }
      t.references :event, foreign_key: { on_delete: :nullify }
      t.string :kind, null: false
      t.string :began_from
      t.timestamps
      t.json :transform
      t.json :kept, null: false, default: {}

      t.index %i[ user_id connection_id ], unique: true
      t.index %i[ user_id project_id ],
        name: "index_drafts_of_new_connections", unique: true, where: "connection_id IS NULL"
    end

    create_table :causes do |t|
      t.references :project, null: false, foreign_key: { on_delete: :restrict }
      t.references :destination, index: false, foreign_key: { on_delete: :cascade }
      t.references :connection, index: false, foreign_key: { on_delete: :cascade }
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
    end

    create_table :deliveries do |t|
      t.references :event, null: false, index: false, foreign_key: { on_delete: :cascade }
      t.references :connection, null: false, index: false, foreign_key: { on_delete: :cascade }
      t.bigint :destination_id, null: false
      t.string :status, null: false, default: "pending"
      t.datetime :next_attempt_at, null: false
      t.datetime :claimed_until
      t.datetime :give_up_at, null: false
      t.datetime :delivered_at
      t.references :cause, index: false, foreign_key: { on_delete: :nullify }
      t.references :resend_of, index: false, foreign_key: { to_table: :deliveries, on_delete: :cascade }
      t.datetime :resent_at
      t.references :resent_by, index: false, foreign_key: { to_table: :users, on_delete: :nullify }
      t.datetime :dismissed_at
      t.references :dismissed_by, index: false, foreign_key: { to_table: :users, on_delete: :nullify }
      t.timestamps
      t.text :last_error
      t.text :skip_reason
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
    end

    create_table :attempts do |t|
      t.references :delivery, null: false, foreign_key: { on_delete: :cascade }
      t.bigint :destination_id, null: false
      t.datetime :sent_at, null: false
      t.integer :duration, null: false
      t.integer :response_code
      t.timestamps
      t.text :error
      t.string :request_line
      t.json :request_headers
      t.text :request_body, null: false
      t.text :response_body
    end

    create_table :cause_checks do |t|
      t.references :cause, null: false, foreign_key: { on_delete: :cascade }
      t.references :user, null: false, index: false, foreign_key: { on_delete: :cascade }
      t.references :delivery, index: false, foreign_key: { on_delete: :nullify }
      t.datetime :ended_at
      t.timestamps
      t.text :error

      t.index :cause_id, name: "index_cause_checks_running", unique: true, where: "ended_at IS NULL"
    end

    create_table :changes do |t|
      t.references :project, foreign_key: { on_delete: :restrict }
      t.string :subject_type, null: false
      t.bigint :subject_id, null: false
      t.string :subject_name, null: false
      t.string :action, null: false
      t.string :actor_name, null: false
      t.datetime :created_at, null: false
      t.json :details, null: false, default: {}

      t.index %i[ subject_type subject_id ]
    end
  end
end
