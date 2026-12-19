# This file is auto-generated from the current state of the database. Instead
# of editing this file, please use the migrations feature of Active Record to
# incrementally modify your database, and then regenerate this schema definition.
#
# This file is the source Rails uses to define your schema when running `bin/rails
# db:schema:load`. When creating a new database, `bin/rails db:schema:load` tends to
# be faster and is potentially less error prone than running all of your
# migrations from scratch. Old migrations may fail to apply correctly if those
# migrations use external dependencies or application code.
#
# It's strongly recommended that you check this file into your version control system.

ActiveRecord::Schema[8.1].define(version: 2026_12_19_060200) do
  # These are extensions that must be enabled in order to support this database
  enable_extension "pg_catalog.plpgsql"

  create_table "attempts", force: :cascade do |t|
    t.bigint "delivery_id", null: false
    t.datetime "sent_at", null: false
    t.integer "duration", null: false
    t.text "request_body", null: false
    t.integer "response_code"
    t.text "response_body"
    t.text "error"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "request_line"
    t.jsonb "request_headers"
    t.index ["delivery_id"], name: "index_attempts_on_delivery_id"
  end

  create_table "cause_checks", force: :cascade do |t|
    t.bigint "cause_id", null: false
    t.bigint "user_id", null: false
    t.bigint "delivery_id"
    t.text "error"
    t.datetime "ended_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["cause_id"], name: "index_cause_checks_on_cause_id"
    t.index ["cause_id"], name: "index_cause_checks_running", unique: true, where: "(ended_at IS NULL)"
  end

  create_table "causes", force: :cascade do |t|
    t.bigint "destination_id"
    t.bigint "connection_id"
    t.string "reason", null: false
    t.datetime "since", null: false
    t.datetime "settled_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["connection_id", "reason"], name: "index_causes_unsettled_of_connection", unique: true, where: "(settled_at IS NULL)"
    t.index ["destination_id", "reason"], name: "index_causes_unsettled_of_destination", unique: true, where: "(settled_at IS NULL)"
    t.index ["settled_at"], name: "index_causes_on_settled_at"
    t.check_constraint "num_nonnulls(destination_id, connection_id) = 1", name: "causes_have_one_place"
  end

  create_table "connections", force: :cascade do |t|
    t.bigint "source_id", null: false
    t.bigint "destination_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.jsonb "transform", null: false
    t.datetime "paused_at"
    t.integer "bundle_over"
    t.integer "bundle_within", default: 60, null: false
    t.index ["destination_id"], name: "index_connections_on_destination_id"
    t.index ["source_id"], name: "index_connections_on_source_id"
  end

  create_table "conversations", force: :cascade do |t|
    t.bigint "connection_id"
    t.string "key", null: false
    t.jsonb "root"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "destination_id"
    t.index ["connection_id"], name: "index_conversations_on_connection_id"
    t.index ["destination_id"], name: "index_conversations_on_destination_id"
    t.index ["key"], name: "index_conversations_on_key", unique: true
    t.check_constraint "num_nonnulls(connection_id, destination_id) = 1", name: "conversations_have_one_owner"
  end

  create_table "deliveries", force: :cascade do |t|
    t.bigint "event_id", null: false
    t.bigint "connection_id", null: false
    t.string "status", default: "pending", null: false
    t.text "last_error"
    t.datetime "delivered_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.datetime "next_attempt_at", null: false
    t.datetime "give_up_at", default: -> { "(now() + 'P3D'::interval)" }, null: false
    t.datetime "bundle_at"
    t.bigint "cause_id"
    t.bigint "resend_of_id"
    t.datetime "resent_at"
    t.bigint "resent_by_id"
    t.datetime "dismissed_at"
    t.bigint "dismissed_by_id"
    t.index ["cause_id", "status", "id"], name: "index_deliveries_by_cause", where: "(cause_id IS NOT NULL)"
    t.index ["connection_id", "delivered_at"], name: "index_deliveries_on_connection_id_and_delivered_at"
    t.index ["connection_id", "id"], name: "index_deliveries_in_line", where: "((status)::text = 'pending'::text)"
    t.index ["connection_id", "status", "created_at"], name: "index_deliveries_on_connection_id_and_status_and_created_at", include: ["event_id"]
    t.index ["created_at"], name: "index_deliveries_on_created_at"
    t.index ["created_at"], name: "index_deliveries_without_cause", where: "(((status)::text = 'failed'::text) AND (cause_id IS NULL))"
    t.index ["event_id", "connection_id"], name: "index_first_deliveries_on_event_id_and_connection_id", unique: true, where: "(resend_of_id IS NULL)"
    t.index ["event_id", "id"], name: "index_deliveries_on_event_id_and_id"
    t.index ["event_id"], name: "index_deliveries_on_event_id_unless_settled", where: "(((status)::text = 'pending'::text) OR ((status)::text = 'failed'::text))"
    t.index ["next_attempt_at"], name: "index_deliveries_on_next_attempt_at", where: "((status)::text = 'pending'::text)"
    t.index ["resend_of_id"], name: "index_deliveries_on_resend_of_id", unique: true, where: "(resend_of_id IS NOT NULL)"
  end

  create_table "destinations", force: :cascade do |t|
    t.string "type", null: false
    t.string "name", null: false
    t.text "config", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "health", default: "up", null: false
    t.integer "failures", default: 0, null: false
    t.datetime "failing_since"
    t.text "last_answer"
    t.datetime "next_turn_at"
  end

  create_table "events", force: :cascade do |t|
    t.bigint "source_id", null: false
    t.jsonb "headers", null: false
    t.text "body", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "request_method"
    t.text "query_string"
    t.string "name"
    t.string "sender_id"
    t.string "signature_check"
    t.datetime "refused_at"
    t.datetime "stored_at"
    t.datetime "answered_at"
    t.string "read_as", default: "json", null: false
    t.text "raw_body"
    t.integer "answer_status", default: 202, null: false
    t.bigint "repeat_of_id"
    t.datetime "sent_anyway_at"
    t.bigint "old_url_id"
    t.bigint "old_secret_id"
    t.index ["created_at"], name: "index_events_on_created_at"
    t.index ["old_secret_id"], name: "index_events_on_old_secret_id", where: "(old_secret_id IS NOT NULL)"
    t.index ["old_url_id"], name: "index_events_on_old_url_id", where: "(old_url_id IS NOT NULL)"
    t.index ["source_id", "id"], name: "index_events_on_source_id_and_id"
    t.index ["source_id", "sender_id"], name: "index_events_on_source_id_and_sender_id", where: "(sender_id IS NOT NULL)"
  end

  create_table "handles", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.string "kind", null: false
    t.string "name", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index "kind, lower((name)::text)", name: "index_handles_on_kind_and_lower_name", unique: true
    t.index ["user_id", "kind"], name: "index_handles_on_user_id_and_kind", unique: true
  end

  create_table "refused_requests", force: :cascade do |t|
    t.bigint "source_id", null: false
    t.integer "status", null: false
    t.string "reason", null: false
    t.boolean "passes", null: false
    t.string "request_method", null: false
    t.text "query_string", null: false
    t.jsonb "headers", null: false
    t.bigint "size", null: false
    t.binary "body"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.text "url"
    t.bigint "old_url_id"
    t.string "check_of"
    t.index ["source_id"], name: "index_refused_requests_on_source_id"
  end

  create_table "retired_credentials", force: :cascade do |t|
    t.bigint "source_id", null: false
    t.string "token"
    t.text "signing_secret"
    t.datetime "works_until", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["source_id"], name: "index_retired_credentials_on_source_id"
    t.index ["token"], name: "index_retired_credentials_on_token", unique: true
    t.check_constraint "num_nonnulls(token, signing_secret) = 1", name: "retired_credentials_is_one"
  end

  create_table "sessions", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.bigint "user_id", null: false
    t.string "ip_address"
    t.string "user_agent"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["user_id"], name: "index_sessions_on_user_id"
  end

  create_table "sources", force: :cascade do |t|
    t.string "name", null: false
    t.string "token", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "kind"
    t.string "signature_check"
    t.text "signing_secret"
    t.boolean "signing_secret_made", default: false, null: false
    t.index ["token"], name: "index_sources_on_token", unique: true
  end

  create_table "url_checks", force: :cascade do |t|
    t.bigint "source_id", null: false
    t.string "kind", null: false
    t.string "request_method", null: false
    t.integer "status", null: false
    t.boolean "passed", null: false
    t.string "note", null: false
    t.text "confirm_url"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["source_id"], name: "index_url_checks_on_source_id"
  end

  create_table "users", force: :cascade do |t|
    t.string "email_address", null: false
    t.string "password_digest"
    t.datetime "deactivated_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "oidc_issuer"
    t.string "oidc_subject"
    t.index ["email_address"], name: "index_users_on_email_address", unique: true
    t.index ["oidc_issuer", "oidc_subject"], name: "index_users_on_oidc_issuer_and_oidc_subject", unique: true
  end

  add_foreign_key "attempts", "deliveries", on_delete: :cascade
  add_foreign_key "cause_checks", "causes", on_delete: :cascade
  add_foreign_key "cause_checks", "deliveries", on_delete: :nullify
  add_foreign_key "cause_checks", "users", on_delete: :cascade
  add_foreign_key "causes", "connections", on_delete: :cascade
  add_foreign_key "causes", "destinations", on_delete: :cascade
  add_foreign_key "connections", "destinations", on_delete: :cascade
  add_foreign_key "connections", "sources", on_delete: :cascade
  add_foreign_key "conversations", "connections", on_delete: :cascade
  add_foreign_key "conversations", "destinations", on_delete: :cascade
  add_foreign_key "deliveries", "causes", on_delete: :nullify
  add_foreign_key "deliveries", "connections", on_delete: :cascade
  add_foreign_key "deliveries", "deliveries", column: "resend_of_id", on_delete: :cascade
  add_foreign_key "deliveries", "events", on_delete: :cascade
  add_foreign_key "deliveries", "users", column: "dismissed_by_id", on_delete: :nullify
  add_foreign_key "deliveries", "users", column: "resent_by_id", on_delete: :nullify
  add_foreign_key "events", "sources", on_delete: :cascade
  add_foreign_key "handles", "users", on_delete: :cascade
  add_foreign_key "refused_requests", "sources", on_delete: :cascade
  add_foreign_key "retired_credentials", "sources", on_delete: :cascade
  add_foreign_key "sessions", "users"
  add_foreign_key "url_checks", "sources", on_delete: :cascade
end
