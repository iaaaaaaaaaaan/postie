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

ActiveRecord::Schema[8.1].define(version: 2026_12_28_154425) do
  create_table "alerts", force: :cascade do |t|
    t.integer "membership_id"
    t.string "about", null: false
    t.string "title", null: false
    t.json "sentences", null: false
    t.string "link_text"
    t.string "url"
    t.integer "tries", default: 0, null: false
    t.datetime "claimed_until"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "destination_id"
    t.boolean "good", default: false, null: false
    t.index ["destination_id"], name: "index_alerts_on_destination_id"
    t.index ["membership_id"], name: "index_alerts_on_membership_id"
  end

  create_table "attempts", force: :cascade do |t|
    t.integer "delivery_id", null: false
    t.bigint "destination_id", null: false
    t.datetime "sent_at", null: false
    t.integer "duration", null: false
    t.integer "response_code"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.text "error"
    t.string "request_line"
    t.json "request_headers"
    t.text "request_body", null: false
    t.text "response_body"
    t.boolean "answer_lost", default: false, null: false
    t.index ["delivery_id"], name: "index_attempts_on_delivery_id"
    t.index ["delivery_id"], name: "index_attempts_with_lost_answers", where: "answer_lost"
  end

  create_table "cause_checks", force: :cascade do |t|
    t.integer "cause_id", null: false
    t.integer "user_id", null: false
    t.integer "delivery_id"
    t.datetime "ended_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.text "error"
    t.json "refused_ids", default: [], null: false
    t.index ["cause_id"], name: "index_cause_checks_on_cause_id"
    t.index ["cause_id"], name: "index_cause_checks_running", unique: true, where: "ended_at IS NULL"
  end

  create_table "causes", force: :cascade do |t|
    t.integer "project_id", null: false
    t.integer "destination_id"
    t.integer "connection_id"
    t.string "reason", null: false
    t.datetime "since", null: false
    t.datetime "answered_at"
    t.datetime "settled_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.datetime "alerted_at"
    t.index ["connection_id", "reason"], name: "index_causes_unsettled_of_connection", unique: true, where: "settled_at IS NULL"
    t.index ["destination_id", "reason"], name: "index_causes_unsettled_of_destination", unique: true, where: "settled_at IS NULL"
    t.index ["project_id"], name: "index_causes_on_project_id"
    t.index ["settled_at"], name: "index_causes_on_settled_at"
    t.check_constraint "(destination_id IS NULL) <> (connection_id IS NULL)", name: "causes_have_one_place"
  end

  create_table "changes", force: :cascade do |t|
    t.integer "project_id"
    t.string "subject_type", null: false
    t.bigint "subject_id", null: false
    t.string "subject_name", null: false
    t.string "action", null: false
    t.string "actor_name", null: false
    t.datetime "created_at", null: false
    t.json "details", default: {}, null: false
    t.index ["project_id"], name: "index_changes_on_project_id"
    t.index ["subject_type", "subject_id"], name: "index_changes_on_subject_type_and_subject_id"
  end

  create_table "connection_versions", force: :cascade do |t|
    t.integer "connection_id", null: false
    t.integer "user_id"
    t.string "kind", null: false
    t.datetime "created_at", null: false
    t.json "transform", null: false
    t.index ["connection_id"], name: "index_connection_versions_on_connection_id"
  end

  create_table "connections", force: :cascade do |t|
    t.integer "project_id", null: false
    t.integer "source_id", null: false
    t.integer "destination_id", null: false
    t.datetime "paused_at"
    t.datetime "deletes_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.json "transform", null: false
    t.index ["destination_id"], name: "index_connections_on_destination_id"
    t.index ["source_id"], name: "index_connections_on_source_id"
  end

  create_table "deliveries", force: :cascade do |t|
    t.integer "event_id", null: false
    t.integer "connection_id", null: false
    t.bigint "destination_id", null: false
    t.string "status", default: "pending", null: false
    t.datetime "next_attempt_at", null: false
    t.datetime "claimed_until"
    t.datetime "give_up_at", null: false
    t.datetime "delivered_at"
    t.integer "cause_id"
    t.integer "resend_of_id"
    t.datetime "resent_at"
    t.integer "resent_by_id"
    t.datetime "dismissed_at"
    t.integer "dismissed_by_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.text "last_error"
    t.text "skip_reason"
    t.json "fields_found"
    t.index ["cause_id", "status", "id"], name: "index_deliveries_on_cause_id_and_status_and_id", where: "cause_id IS NOT NULL"
    t.index ["claimed_until"], name: "index_deliveries_on_claimed_until", where: "claimed_until IS NOT NULL"
    t.index ["connection_id", "id"], name: "index_deliveries_in_line", where: "status = 'pending'"
    t.index ["connection_id", "status", "created_at", "event_id"], name: "index_deliveries_on_connection_id_and_status_and_created_at"
    t.index ["created_at"], name: "index_deliveries_on_created_at"
    t.index ["event_id", "connection_id", "status"], name: "index_deliveries_on_event_id_and_connection_id_and_status"
    t.index ["event_id", "connection_id"], name: "index_deliveries_on_event_id_and_connection_id", unique: true, where: "resend_of_id IS NULL"
    t.index ["event_id"], name: "index_deliveries_on_event_id_unless_settled", where: "status = 'pending' OR status = 'failed'"
    t.index ["next_attempt_at"], name: "index_deliveries_on_next_attempt_at", where: "status = 'pending'"
    t.index ["resend_of_id"], name: "index_deliveries_on_resend_of_id", unique: true, where: "resend_of_id IS NOT NULL"
  end

  create_table "destinations", force: :cascade do |t|
    t.integer "project_id", null: false
    t.string "type", null: false
    t.string "name", null: false
    t.string "health", default: "up", null: false
    t.integer "failures", default: 0, null: false
    t.datetime "failing_since"
    t.datetime "next_turn_at"
    t.datetime "deletes_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.text "config", null: false
    t.text "last_answer"
    t.index ["project_id", "id"], name: "index_destinations_on_project_id_and_id", unique: true
  end

  create_table "drafts", force: :cascade do |t|
    t.integer "project_id", null: false
    t.integer "user_id", null: false
    t.integer "connection_id"
    t.integer "source_id"
    t.integer "destination_id"
    t.integer "event_id"
    t.string "kind", null: false
    t.string "began_from"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.json "transform"
    t.json "kept", default: {}, null: false
    t.index ["connection_id"], name: "index_drafts_on_connection_id"
    t.index ["destination_id"], name: "index_drafts_on_destination_id"
    t.index ["event_id"], name: "index_drafts_on_event_id"
    t.index ["project_id"], name: "index_drafts_on_project_id"
    t.index ["source_id"], name: "index_drafts_on_source_id"
    t.index ["user_id", "connection_id"], name: "index_drafts_on_user_id_and_connection_id", unique: true
    t.index ["user_id", "project_id"], name: "index_drafts_of_new_connections", unique: true, where: "connection_id IS NULL"
  end

  create_table "events", force: :cascade do |t|
    t.integer "source_id", null: false
    t.string "name"
    t.string "topic"
    t.string "sender_id"
    t.bigint "repeat_of_id"
    t.string "signature_check"
    t.bigint "old_url_id"
    t.bigint "old_secret_id"
    t.integer "pasted_by_id"
    t.datetime "refused_at"
    t.datetime "sent_at"
    t.string "read_as", default: "json", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.text "what"
    t.text "link"
    t.text "query_string"
    t.json "headers", null: false
    t.text "body", null: false
    t.text "raw_body"
    t.index ["created_at"], name: "index_events_on_created_at"
    t.index ["old_secret_id"], name: "index_events_on_old_secret_id", where: "old_secret_id IS NOT NULL"
    t.index ["old_url_id"], name: "index_events_on_old_url_id", where: "old_url_id IS NOT NULL"
    t.index ["source_id", "id"], name: "index_events_on_source_id_and_id"
    t.index ["source_id", "sender_id"], name: "index_events_on_source_id_and_sender_id", where: "sender_id IS NOT NULL"
    t.index ["source_id", "topic", "id"], name: "index_events_on_source_id_and_topic_and_id"
  end

  create_table "lost_fields", force: :cascade do |t|
    t.integer "connection_id", null: false
    t.string "path", null: false
    t.datetime "since", null: false
    t.datetime "closed_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.json "topics", default: [], null: false
    t.datetime "alerted_at"
    t.index ["connection_id", "path"], name: "index_lost_fields_on_connection_id_and_path", unique: true
  end

  create_table "memberships", force: :cascade do |t|
    t.integer "project_id", null: false
    t.integer "user_id", null: false
    t.boolean "admin", default: false, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["project_id"], name: "index_memberships_on_project_id"
    t.index ["user_id", "project_id"], name: "index_memberships_on_user_id_and_project_id", unique: true
  end

  create_table "projects", force: :cascade do |t|
    t.string "name", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "alert_destination_id"
  end

  create_table "refused_requests", force: :cascade do |t|
    t.integer "source_id", null: false
    t.integer "status", null: false
    t.string "reason", null: false
    t.boolean "passes", null: false
    t.string "check_of"
    t.bigint "old_url_id"
    t.bigint "size", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "request_method", null: false
    t.text "query_string", null: false
    t.json "headers", null: false
    t.binary "body"
    t.index ["source_id"], name: "index_refused_requests_on_source_id"
  end

  create_table "retired_credentials", force: :cascade do |t|
    t.integer "source_id", null: false
    t.string "token"
    t.text "signing_secret"
    t.datetime "works_until", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "aws_account"
    t.index ["source_id"], name: "index_retired_credentials_on_source_id"
    t.index ["token"], name: "index_retired_credentials_on_token", unique: true
    t.check_constraint "(token IS NULL) <> (signing_secret IS NULL)", name: "retired_credentials_is_one"
  end

  create_table "sessions", id: :string, force: :cascade do |t|
    t.integer "user_id", null: false
    t.string "signed_in_with", default: "password", null: false
    t.string "ip_address"
    t.string "user_agent"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["user_id"], name: "index_sessions_on_user_id"
  end

  create_table "sources", force: :cascade do |t|
    t.integer "project_id", null: false
    t.string "name", null: false
    t.string "kind"
    t.string "token", null: false
    t.string "signature_check"
    t.text "signing_secret"
    t.datetime "signing_secret_made_at"
    t.datetime "deletes_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "aws_account"
    t.index ["project_id", "id"], name: "index_sources_on_project_id_and_id", unique: true
    t.index ["token"], name: "index_sources_on_token", unique: true
  end

  create_table "url_checks", force: :cascade do |t|
    t.integer "source_id", null: false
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
    t.string "full_name"
    t.string "password_digest"
    t.string "oidc_issuer"
    t.string "oidc_subject"
    t.boolean "owner", default: false, null: false
    t.datetime "deactivated_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.boolean "active_at_provider"
    t.index ["email_address"], name: "index_users_on_email_address", unique: true
    t.index ["oidc_issuer", "oidc_subject"], name: "index_users_on_oidc_issuer_and_oidc_subject", unique: true
    t.index ["owner"], name: "index_users_on_owner", unique: true, where: "owner"
  end

  add_foreign_key "alerts", "destinations", on_delete: :cascade
  add_foreign_key "alerts", "memberships", on_delete: :cascade
  add_foreign_key "attempts", "deliveries", on_delete: :cascade
  add_foreign_key "cause_checks", "causes", on_delete: :cascade
  add_foreign_key "cause_checks", "deliveries", on_delete: :nullify
  add_foreign_key "cause_checks", "users", on_delete: :cascade
  add_foreign_key "causes", "connections", on_delete: :cascade
  add_foreign_key "causes", "destinations", on_delete: :cascade
  add_foreign_key "causes", "projects", on_delete: :restrict
  add_foreign_key "changes", "projects", on_delete: :restrict
  add_foreign_key "connection_versions", "connections", on_delete: :cascade
  add_foreign_key "connection_versions", "users", on_delete: :nullify
  add_foreign_key "connections", "destinations", column: ["project_id", "destination_id"], primary_key: ["project_id", "id"], on_delete: :cascade
  add_foreign_key "connections", "sources", column: ["project_id", "source_id"], primary_key: ["project_id", "id"], on_delete: :cascade
  add_foreign_key "deliveries", "causes", on_delete: :nullify
  add_foreign_key "deliveries", "connections", on_delete: :cascade
  add_foreign_key "deliveries", "deliveries", column: "resend_of_id", on_delete: :cascade
  add_foreign_key "deliveries", "events", on_delete: :cascade
  add_foreign_key "deliveries", "users", column: "dismissed_by_id", on_delete: :nullify
  add_foreign_key "deliveries", "users", column: "resent_by_id", on_delete: :nullify
  add_foreign_key "destinations", "projects", on_delete: :restrict
  add_foreign_key "drafts", "connections", on_delete: :cascade
  add_foreign_key "drafts", "destinations", on_delete: :nullify
  add_foreign_key "drafts", "events", on_delete: :nullify
  add_foreign_key "drafts", "projects", on_delete: :restrict
  add_foreign_key "drafts", "sources", on_delete: :nullify
  add_foreign_key "drafts", "users", on_delete: :cascade
  add_foreign_key "events", "sources", on_delete: :cascade
  add_foreign_key "events", "users", column: "pasted_by_id", on_delete: :nullify
  add_foreign_key "lost_fields", "connections", on_delete: :cascade
  add_foreign_key "memberships", "projects", on_delete: :restrict
  add_foreign_key "memberships", "users", on_delete: :cascade
  add_foreign_key "projects", "destinations", column: "alert_destination_id", on_delete: :nullify
  add_foreign_key "refused_requests", "sources", on_delete: :cascade
  add_foreign_key "retired_credentials", "sources", on_delete: :cascade
  add_foreign_key "sessions", "users"
  add_foreign_key "sources", "projects", on_delete: :restrict
  add_foreign_key "url_checks", "sources", on_delete: :cascade
end
