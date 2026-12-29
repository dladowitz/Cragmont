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

ActiveRecord::Schema[8.1].define(version: 2026_12_29_010000) do
  # These are extensions that must be enabled in order to support this database
  enable_extension "pg_catalog.plpgsql"

  create_table "active_storage_attachments", force: :cascade do |t|
    t.bigint "blob_id", null: false
    t.datetime "created_at", null: false
    t.string "name", null: false
    t.bigint "record_id", null: false
    t.string "record_type", null: false
    t.index ["blob_id"], name: "index_active_storage_attachments_on_blob_id"
    t.index ["record_type", "record_id", "name", "blob_id"], name: "index_active_storage_attachments_uniqueness", unique: true
  end

  create_table "active_storage_blobs", force: :cascade do |t|
    t.bigint "byte_size", null: false
    t.string "checksum"
    t.string "content_type"
    t.datetime "created_at", null: false
    t.string "filename", null: false
    t.string "key", null: false
    t.text "metadata"
    t.string "service_name", null: false
    t.index ["key"], name: "index_active_storage_blobs_on_key", unique: true
  end

  create_table "active_storage_variant_records", force: :cascade do |t|
    t.bigint "blob_id", null: false
    t.string "variation_digest", null: false
    t.index ["blob_id", "variation_digest"], name: "index_active_storage_variant_records_uniqueness", unique: true
  end

  create_table "album_covers", force: :cascade do |t|
    t.string "album_url", null: false
    t.datetime "created_at", null: false
    t.string "source_url"
    t.datetime "updated_at", null: false
    t.index ["album_url"], name: "index_album_covers_on_album_url", unique: true
  end

  create_table "campgrounds", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "location", null: false
    t.string "name", null: false
    t.text "notes"
    t.datetime "updated_at", null: false
    t.string "website"
    t.boolean "recreation_gov", default: false, null: false
    t.index ["name"], name: "index_campgrounds_on_name"
  end

  create_table "campsite_acknowledgments", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.bigint "campsite_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "payer_name", limit: 100
    t.string "payment_method"
    t.bigint "payer_id"
    t.index ["campsite_id"], name: "index_campsite_acknowledgments_on_campsite_id"
    t.index ["payer_id"], name: "index_campsite_acknowledgments_on_payer_id"
    t.index ["user_id", "campsite_id"], name: "index_campsite_acknowledgments_on_user_id_and_campsite_id", unique: true
  end

  create_table "campsite_cancellations", force: :cascade do |t|
    t.bigint "campsite_id", null: false
    t.bigint "reimbursement_attempt_id"
    t.bigint "holder_id"
    t.bigint "requested_by_id"
    t.bigint "reviewed_by_id"
    t.integer "reimbursed_cents", null: false
    t.integer "estimated_cents", null: false
    t.datetime "confirmed_at"
    t.datetime "no_refund_reported_at"
    t.datetime "reviewed_at"
    t.integer "checkout_cents"
    t.integer "checkout_version", default: 0, null: false
    t.string "stripe_session_id"
    t.string "stripe_payment_intent_id"
    t.integer "returned_cents"
    t.datetime "paid_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "reminders_sent", default: 0, null: false
    t.datetime "reminders_stopped_at"
    t.integer "cancellation_reminders_sent", default: 0, null: false
    t.index ["campsite_id"], name: "index_campsite_cancellations_on_campsite_id", unique: true
    t.index ["holder_id"], name: "index_campsite_cancellations_on_holder_id"
    t.index ["reimbursement_attempt_id"], name: "index_campsite_cancellations_on_reimbursement_attempt_id"
    t.index ["requested_by_id"], name: "index_campsite_cancellations_on_requested_by_id"
    t.index ["reviewed_by_id"], name: "index_campsite_cancellations_on_reviewed_by_id"
    t.index ["stripe_payment_intent_id"], name: "index_campsite_cancellations_on_stripe_payment_intent_id", unique: true
    t.index ["stripe_session_id"], name: "index_campsite_cancellations_on_stripe_session_id", unique: true
    t.check_constraint "estimated_cents >= 0 AND estimated_cents <= reimbursed_cents AND checkout_cents >= 50 AND checkout_cents <= reimbursed_cents", name: "cancellation_amounts"
    t.check_constraint "paid_at IS NULL AND returned_cents IS NULL AND stripe_payment_intent_id IS NULL OR paid_at IS NOT NULL AND returned_cents IS NOT NULL AND checkout_cents IS NOT NULL AND returned_cents = checkout_cents AND stripe_payment_intent_id IS NOT NULL AND stripe_session_id IS NOT NULL AND no_refund_reported_at IS NULL", name: "cancellation_settlement"
  end

  create_table "campsite_parking_spots", force: :cascade do |t|
    t.bigint "assigned_campsite_signup_id"
    t.bigint "campsite_id", null: false
    t.datetime "created_at", null: false
    t.integer "position", null: false
    t.string "status", default: "unassigned", null: false
    t.datetime "updated_at", null: false
    t.index ["assigned_campsite_signup_id"], name: "index_parking_spots_on_assigned_signup", unique: true, where: "(assigned_campsite_signup_id IS NOT NULL)"
    t.index ["campsite_id", "position"], name: "index_campsite_parking_spots_on_campsite_id_and_position", unique: true
    t.index ["campsite_id"], name: "index_campsite_parking_spots_on_campsite_id"
  end

  create_table "campsite_reimbursement_attempts", force: :cascade do |t|
    t.bigint "campsite_reimbursement_id", null: false
    t.bigint "recipient_id"
    t.bigint "initiated_by_id"
    t.bigint "manual_sender_id"
    t.string "recipient_name"
    t.string "initiator_name"
    t.string "manual_sender_name"
    t.string "trip_name"
    t.string "site_label"
    t.integer "amount_cents", null: false
    t.string "currency", default: "USD", null: false
    t.string "source", null: false
    t.string "method", null: false
    t.string "status", null: false
    t.text "destination_identifier"
    t.datetime "destination_confirmed_at"
    t.string "paypal_environment"
    t.string "sender_batch_id"
    t.string "sender_item_id"
    t.string "request_id"
    t.string "provider_batch_id"
    t.string "provider_item_id"
    t.string "provider_transaction_id"
    t.string "provider_status"
    t.integer "provider_fee_cents"
    t.string "failure_code"
    t.string "provider_debug_id"
    t.datetime "submitted_at"
    t.datetime "last_submitted_at"
    t.datetime "completed_at"
    t.string "manual_reference"
    t.text "manual_notes"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "venmo_recipient_type"
    t.string "paypal_recipient_type"
    t.date "expense_date"
    t.string "expense_description", limit: 1000
    t.string "expense_paid_to", limit: 255
    t.index ["campsite_reimbursement_id"], name: "index_reimbursement_attempts_on_reimbursement"
    t.index ["campsite_reimbursement_id"], name: "index_reimbursement_attempts_on_single_payment", unique: true, where: "((status)::text = ANY ((ARRAY['queued'::character varying, 'processing'::character varying, 'unclaimed'::character varying, 'held'::character varying, 'blocked'::character varying, 'succeeded'::character varying])::text[]))"
    t.index ["initiated_by_id"], name: "index_campsite_reimbursement_attempts_on_initiated_by_id"
    t.index ["manual_sender_id"], name: "index_campsite_reimbursement_attempts_on_manual_sender_id"
    t.index ["provider_batch_id"], name: "index_reimbursement_attempts_on_provider_batch_id", unique: true
    t.index ["provider_item_id"], name: "index_reimbursement_attempts_on_provider_item_id", unique: true
    t.index ["recipient_id"], name: "index_campsite_reimbursement_attempts_on_recipient_id"
    t.index ["request_id"], name: "index_reimbursement_attempts_on_request_id", unique: true
    t.index ["sender_batch_id"], name: "index_reimbursement_attempts_on_sender_batch_id", unique: true
    t.index ["sender_item_id"], name: "index_reimbursement_attempts_on_sender_item_id", unique: true
    t.index ["source", "status"], name: "index_reimbursement_attempts_on_source_status"
    t.check_constraint "amount_cents >= 0 AND currency::text = 'USD'::text", name: "campsite_reimbursement_usd_amount"
    t.check_constraint "expense_date IS NOT NULL OR expense_paid_to IS NULL", name: "only_expense_attempts_have_paid_to"
    t.check_constraint "trip_name IS NOT NULL AND site_label IS NOT NULL AND expense_date IS NULL AND expense_description IS NULL OR trip_name IS NULL AND site_label IS NULL AND expense_date IS NOT NULL AND expense_description IS NOT NULL", name: "reimbursement_attempt_details"
  end

  create_table "campsite_reimbursement_notices", force: :cascade do |t|
    t.bigint "campsite_reimbursement_attempt_id", null: false
    t.string "status", null: false
    t.datetime "delivered_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["campsite_reimbursement_attempt_id", "status"], name: "index_reimbursement_notices_on_attempt_status", unique: true
  end

  create_table "campsite_reimbursements", force: :cascade do |t|
    t.bigint "campsite_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "reimbursement_request_id"
    t.index ["campsite_id"], name: "index_campsite_reimbursements_on_campsite_id", unique: true
    t.index ["reimbursement_request_id"], name: "index_campsite_reimbursements_on_reimbursement_request_id", unique: true
    t.check_constraint "campsite_id IS NULL OR reimbursement_request_id IS NULL", name: "single_reimbursement_owner"
  end

  create_table "campsite_signup_minors", force: :cascade do |t|
    t.integer "age", null: false
    t.datetime "created_at", null: false
    t.string "first_name", null: false
    t.string "last_name", null: false
    t.string "relationship", null: false
    t.bigint "campsite_signup_id", null: false
    t.datetime "updated_at", null: false
    t.index ["age"], name: "index_campsite_signup_minors_on_age"
    t.index ["campsite_signup_id"], name: "index_campsite_signup_minors_on_campsite_signup_id"
  end

  create_table "campsite_signup_payment_refunds", force: :cascade do |t|
    t.bigint "campsite_signup_payment_id", null: false
    t.string "status", default: "pending", null: false
    t.integer "amount_cents", null: false
    t.string "currency", default: "usd", null: false
    t.string "source", default: "stripe", null: false
    t.string "stripe_refund_id"
    t.string "stripe_status"
    t.text "failure_reason"
    t.text "reason"
    t.datetime "refunded_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "initiated_by", default: "system", null: false
    t.bigint "refunded_by_id"
    t.string "refund_type", default: "automatic", null: false
    t.string "paypal_refund_id"
    t.uuid "paypal_request_id"
    t.datetime "paypal_submitted_at"
    t.index ["paypal_request_id"], name: "index_campsite_signup_payment_refunds_on_paypal_request_id", unique: true
    t.index ["paypal_refund_id"], name: "index_campsite_signup_payment_refunds_on_paypal_refund_id", unique: true
    t.index ["campsite_signup_payment_id"], name: "idx_on_campsite_signup_payment_id_82d8e6042f"
    t.index ["initiated_by"], name: "index_campsite_signup_payment_refunds_on_initiated_by"
    t.index ["refund_type"], name: "index_campsite_signup_payment_refunds_on_refund_type"
    t.index ["refunded_by_id"], name: "index_campsite_signup_payment_refunds_on_refunded_by_id"
    t.index ["status"], name: "index_campsite_signup_payment_refunds_on_status"
    t.index ["stripe_refund_id"], name: "index_campsite_signup_payment_refunds_on_stripe_refund", unique: true, where: "(stripe_refund_id IS NOT NULL)"
  end

  create_table "campsite_signup_payments", force: :cascade do |t|
    t.bigint "campsite_signup_id", null: false
    t.bigint "created_by_id"
    t.string "source", default: "stripe", null: false
    t.string "status", default: "pending", null: false
    t.integer "amount_cents", default: 0, null: false
    t.string "currency", default: "usd", null: false
    t.integer "refunded_amount_cents", default: 0, null: false
    t.string "stripe_checkout_session_id"
    t.string "stripe_payment_intent_id"
    t.text "checkout_url"
    t.datetime "expires_at"
    t.datetime "paid_at"
    t.datetime "expired_at"
    t.string "manual_payment_method"
    t.datetime "manual_paid_at"
    t.text "waived_reason"
    t.text "note"
    t.string "previous_signup_status"
    t.jsonb "pricing_snapshot", default: {}, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.datetime "checkout_expires_at"
    t.integer "stripe_processing_fee_cents"
    t.string "paypal_environment"
    t.string "paypal_item_description", limit: 127
    t.string "paypal_order_id"
    t.string "paypal_capture_id"
    t.uuid "paypal_request_id"
    t.datetime "paypal_capture_started_at"
    t.integer "paypal_processing_fee_cents"
    t.string "paypal_card_mode"
    t.boolean "paypal_wallet_enabled", default: false, null: false
    t.boolean "paypal_venmo_enabled", default: false, null: false
    t.index ["paypal_request_id"], name: "index_campsite_signup_payments_on_paypal_request_id", unique: true
    t.index ["paypal_order_id"], name: "index_campsite_signup_payments_on_paypal_order_id", unique: true
    t.index ["paypal_capture_id"], name: "index_campsite_signup_payments_on_paypal_capture_id", unique: true
    t.index ["campsite_signup_id"], name: "index_campsite_signup_payments_on_campsite_signup_id"
    t.index ["created_by_id"], name: "index_campsite_signup_payments_on_created_by_id"
    t.index ["source"], name: "index_campsite_signup_payments_on_source"
    t.index ["status"], name: "index_campsite_signup_payments_on_status"
    t.index ["stripe_checkout_session_id"], name: "index_campsite_signup_payments_on_stripe_session", unique: true, where: "(stripe_checkout_session_id IS NOT NULL)"
    t.index ["stripe_payment_intent_id"], name: "index_campsite_signup_payments_on_stripe_payment_intent_id"
    t.check_constraint "paypal_card_mode::text = ANY (ARRAY['wallet'::character varying, 'guest'::character varying, 'advanced'::character varying]::text[])", name: "campsite_signup_payments_valid_paypal_card_mode"
  end

  create_table "campsite_signups", force: :cascade do |t|
    t.bigint "campsite_id"
    t.datetime "created_at", null: false
    t.string "status", default: "confirmed", null: false
    t.bigint "trip_id", null: false
    t.datetime "updated_at", null: false
    t.bigint "user_id", null: false
    t.datetime "waiver_acknowledged_at"
    t.text "waiver_acknowledgement_text"
    t.string "waiver_acknowledgement_text_digest"
    t.string "waiver_ip_address"
    t.string "waiver_signature_digest"
    t.datetime "waiver_signed_at"
    t.string "waiver_signer_name"
    t.text "waiver_text"
    t.string "waiver_text_digest"
    t.string "waiver_user_agent"
    t.date "arrival_date"
    t.date "checkout_date"
    t.datetime "waitlist_eligible_at"
    t.bigint "guest_of_signup_id"
    t.integer "guest_position"
    t.bigint "waiver_id"
    t.index ["arrival_date"], name: "index_campsite_signups_on_arrival_date"
    t.index ["campsite_id"], name: "index_campsite_signups_on_campsite_id"
    t.index ["checkout_date"], name: "index_campsite_signups_on_checkout_date"
    t.index ["guest_of_signup_id", "guest_position"], name: "index_campsite_signups_on_guest_signup_position", where: "(guest_of_signup_id IS NOT NULL)"
    t.index ["guest_of_signup_id"], name: "index_campsite_signups_on_guest_of_signup_id"
    t.index ["status"], name: "index_campsite_signups_on_status"
    t.index ["trip_id", "user_id"], name: "index_campsite_signups_on_active_trip_user", unique: true, where: "((status)::text <> 'canceled'::text)"
    t.index ["trip_id"], name: "index_campsite_signups_on_trip_id"
    t.index ["user_id"], name: "index_campsite_signups_on_user_id"
    t.index ["waitlist_eligible_at"], name: "index_campsite_signups_on_waitlist_eligible_at"
    t.index ["waiver_acknowledged_at"], name: "index_campsite_signups_on_waiver_acknowledged_at"
    t.index ["waiver_acknowledgement_text_digest"], name: "index_campsite_signups_on_waiver_acknowledgement_text_digest"
    t.index ["waiver_id"], name: "index_campsite_signups_on_waiver_id"
    t.index ["waiver_signature_digest"], name: "index_campsite_signups_on_waiver_signature_digest"
    t.index ["waiver_signed_at"], name: "index_campsite_signups_on_waiver_signed_at"
    t.index ["waiver_text_digest"], name: "index_campsite_signups_on_waiver_text_digest"
  end

  create_table "campsites", force: :cascade do |t|
    t.date "arrival_date", null: false
    t.bigint "campground_id", null: false
    t.string "campsite_url"
    t.integer "car_capacity", null: false
    t.date "checkout_date", null: false
    t.datetime "created_at", null: false
    t.boolean "direct_signups_enabled_until_full", default: false, null: false
    t.text "notes"
    t.integer "participant_capacity", null: false
    t.bigint "registered_by_id"
    t.integer "registration_fee_cents", default: 0, null: false
    t.string "registration_number"
    t.datetime "registration_reimbursed_at"
    t.bigint "registration_reimbursed_by_id"
    t.string "registration_reimbursement_method"
    t.text "registration_reimbursement_notes"
    t.bigint "registration_reimbursement_recorded_by_id"
    t.datetime "signups_locked_at"
    t.string "site_number", null: false
    t.bigint "trip_id", null: false
    t.datetime "updated_at", null: false
    t.index ["arrival_date"], name: "index_campsites_on_arrival_date"
    t.index ["campground_id"], name: "index_campsites_on_campground_id"
    t.index ["registered_by_id"], name: "index_campsites_on_registered_by_id"
    t.index ["registration_reimbursed_by_id"], name: "index_campsites_on_registration_reimbursed_by_id"
    t.index ["registration_reimbursement_recorded_by_id"], name: "index_campsites_on_registration_reimbursement_recorded_by_id"
    t.index ["signups_locked_at"], name: "index_campsites_on_signups_locked_at"
    t.index ["trip_id"], name: "index_campsites_on_trip_id"
  end

  create_table "ccc_group_changes", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.bigint "requested_by_id", null: false
    t.boolean "add_member", null: false
    t.string "address_fingerprint", null: false
    t.string "status", default: "pending", null: false
    t.integer "attempts", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["user_id", "id"], name: "index_ccc_group_changes_on_user_id_and_id"
    t.index ["user_id"], name: "index_ccc_group_changes_on_user_id", unique: true, where: "((status)::text = 'pending'::text)"
  end

  create_table "class_signups", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "status", default: "confirmed", null: false
    t.bigint "trip_id", null: false
    t.datetime "updated_at", null: false
    t.bigint "user_id", null: false
    t.index ["status"], name: "index_class_signups_on_status"
    t.index ["trip_id", "user_id"], name: "index_class_signups_on_active_trip_user", unique: true, where: "((status)::text <> 'canceled'::text)"
    t.index ["trip_id"], name: "index_class_signups_on_trip_id"
    t.index ["user_id"], name: "index_class_signups_on_user_id"
  end

  create_table "climbing_partner_requests", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.bigint "trip_id", null: false
    t.datetime "updated_at", null: false
    t.bigint "user_id", null: false
    t.index ["trip_id", "user_id"], name: "index_climbing_partner_requests_on_trip_id_and_user_id", unique: true
    t.index ["trip_id"], name: "index_climbing_partner_requests_on_trip_id"
    t.index ["user_id"], name: "index_climbing_partner_requests_on_user_id"
  end

  create_table "content_pages", force: :cascade do |t|
    t.text "body", null: false
    t.datetime "created_at", null: false
    t.string "slug", null: false
    t.string "subtitle"
    t.string "title", null: false
    t.datetime "updated_at", null: false
    t.index ["slug"], name: "index_content_pages_on_slug", unique: true
  end

  create_table "database_storage_alerts", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.date "last_sent_on"
    t.index ["user_id"], name: "index_database_storage_alerts_on_user_id", unique: true
  end

  create_table "day_trip_signup_minors", force: :cascade do |t|
    t.integer "age", null: false
    t.datetime "created_at", null: false
    t.bigint "day_trip_signup_id", null: false
    t.string "first_name", null: false
    t.string "last_name", null: false
    t.string "relationship", null: false
    t.datetime "updated_at", null: false
    t.index ["age"], name: "index_day_trip_signup_minors_on_age"
    t.index ["day_trip_signup_id"], name: "index_day_trip_signup_minors_on_day_trip_signup_id"
  end

  create_table "day_trip_signups", force: :cascade do |t|
    t.boolean "cams_nuts_and_trad_anchor", default: false, null: false
    t.text "climbing_abilities"
    t.boolean "clip_stick", default: false, null: false
    t.integer "crash_pad_count", default: 0, null: false
    t.datetime "created_at", null: false
    t.bigint "guest_of_day_trip_signup_id"
    t.integer "guest_position"
    t.boolean "quickdraws_and_sport_anchor", default: false, null: false
    t.boolean "rope_60m", default: false, null: false
    t.boolean "rope_70m", default: false, null: false
    t.string "status", default: "confirmed", null: false
    t.bigint "trip_id", null: false
    t.datetime "updated_at", null: false
    t.bigint "user_id", null: false
    t.datetime "waiver_acknowledged_at"
    t.text "waiver_acknowledgement_text"
    t.string "waiver_acknowledgement_text_digest"
    t.string "waiver_ip_address"
    t.string "waiver_signature_digest"
    t.datetime "waiver_signed_at"
    t.string "waiver_signer_name"
    t.text "waiver_text"
    t.string "waiver_text_digest"
    t.string "waiver_user_agent"
    t.index ["guest_of_day_trip_signup_id", "guest_position"], name: "index_day_trip_signups_on_guest_signup_position", where: "(guest_of_day_trip_signup_id IS NOT NULL)"
    t.index ["guest_of_day_trip_signup_id"], name: "index_day_trip_signups_on_guest_of_day_trip_signup_id"
    t.index ["status"], name: "index_day_trip_signups_on_status"
    t.index ["trip_id", "user_id"], name: "index_day_trip_signups_on_active_trip_user", unique: true, where: "((status)::text <> 'canceled'::text)"
    t.index ["trip_id"], name: "index_day_trip_signups_on_trip_id"
    t.index ["user_id"], name: "index_day_trip_signups_on_user_id"
  end

  create_table "help_notification_subscribers", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "email", null: false
    t.datetime "updated_at", null: false
    t.index "lower((email)::text)", name: "index_help_notification_subscribers_on_lower_email", unique: true
  end

  create_table "help_request_replies", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.bigint "help_request_id", null: false
    t.text "message", null: false
    t.datetime "updated_at", null: false
    t.bigint "user_id", null: false
    t.index ["help_request_id"], name: "index_help_request_replies_on_help_request_id"
    t.index ["user_id"], name: "index_help_request_replies_on_user_id"
  end

  create_table "help_requests", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "email", null: false
    t.datetime "last_replied_at"
    t.text "message", null: false
    t.string "name", null: false
    t.string "reason", null: false
    t.string "status", default: "open", null: false
    t.string "subject", null: false
    t.datetime "updated_at", null: false
    t.bigint "user_id"
    t.index ["email"], name: "index_help_requests_on_email"
    t.index ["reason"], name: "index_help_requests_on_reason"
    t.index ["status"], name: "index_help_requests_on_status"
    t.index ["user_id"], name: "index_help_requests_on_user_id"
  end

  create_table "how_to_images", force: :cascade do |t|
    t.bigint "how_to_id", null: false
    t.binary "png"
    t.index ["how_to_id"], name: "index_how_to_images_on_how_to_id"
  end

  create_table "how_tos", force: :cascade do |t|
    t.boolean "public_guide", default: false, null: false
    t.jsonb "content", null: false
    t.boolean "published", default: false, null: false
    t.integer "lock_version", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.datetime "archived_at"
    t.check_constraint "archived_at IS NULL OR NOT published", name: "archived_guides_unpublished"
  end

  create_table "job_schedules", force: :cascade do |t|
    t.string "key", null: false
    t.boolean "enabled", default: true, null: false
    t.string "interval", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["key"], name: "index_job_schedules_on_key", unique: true
  end

  create_table "memory_recordings", force: :cascade do |t|
    t.datetime "started_at", null: false
    t.datetime "ends_at"
    t.datetime "stopped_at"
    t.index "(1)", name: "one_rolling_memory_history", unique: true, where: "(ends_at IS NULL)"
    t.index ["ends_at"], name: "index_memory_recordings_on_ends_at"
  end

  create_table "memory_samples", force: :cascade do |t|
    t.bigint "memory_recording_id", null: false
    t.integer "slot", null: false
    t.datetime "captured_at", null: false
    t.jsonb "reading", null: false
    t.index ["memory_recording_id", "slot"], name: "index_memory_samples_on_memory_recording_id_and_slot", unique: true
  end

  create_table "partner_companies", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.text "description"
    t.string "name", null: false
    t.string "primary_contact_email", null: false
    t.string "primary_contact_name", null: false
    t.string "primary_contact_phone", null: false
    t.string "secondary_contact_email"
    t.string "secondary_contact_name"
    t.string "secondary_contact_phone"
    t.datetime "updated_at", null: false
    t.text "website_url", null: false
    t.index ["name"], name: "index_partner_companies_on_name"
  end

  create_table "payment_provider_changes", force: :cascade do |t|
    t.bigint "actor_id", null: false
    t.bigint "user_id"
    t.string "previous_provider"
    t.string "new_provider"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "previous_paypal_card_mode"
    t.string "new_paypal_card_mode"
    t.boolean "previous_paypal_wallet_enabled"
    t.boolean "new_paypal_wallet_enabled"
    t.boolean "previous_paypal_venmo_enabled"
    t.boolean "new_paypal_venmo_enabled"
  end

  create_table "payout_destinations", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.string "wallet", null: false
    t.text "identifier", null: false
    t.datetime "confirmed_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "venmo_recipient_type"
    t.string "paypal_recipient_type"
    t.index ["user_id"], name: "index_payout_destinations_on_user_id", unique: true
  end

  create_table "reimbursement_requests", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.bigint "campground_id"
    t.date "arrival_date"
    t.date "checkout_date"
    t.string "registration_number"
    t.decimal "fees_paid", precision: 12, scale: 2, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "status", default: "pending", null: false
    t.string "campsite_number"
    t.bigint "campsite_id"
    t.jsonb "field_confirmations", default: {}, null: false
    t.bigint "last_confirmed_by_id"
    t.bigint "campsite_cancellation_id"
    t.bigint "campsite_created_by_id"
    t.text "denial_reason"
    t.bigint "denied_by_id"
    t.datetime "denied_at"
    t.string "request_type", default: "campsite_registration", null: false
    t.date "expense_date"
    t.string "description", limit: 1000
    t.string "paid_to", limit: 255
    t.uuid "submission_key"
    t.datetime "finance_review_started_at"
    t.index ["campground_id"], name: "index_reimbursement_requests_on_campground_id"
    t.index ["campsite_cancellation_id"], name: "one_active_fee_request_per_cancellation", unique: true, where: "((campsite_cancellation_id IS NOT NULL) AND ((status)::text <> 'withdrawn'::text))"
    t.index ["campsite_created_by_id"], name: "index_reimbursement_requests_on_campsite_created_by_id"
    t.index ["campsite_id"], name: "index_reimbursement_requests_on_campsite_id", unique: true
    t.index ["denied_by_id"], name: "index_reimbursement_requests_on_denied_by_id"
    t.index ["last_confirmed_by_id"], name: "index_reimbursement_requests_on_last_confirmed_by_id"
    t.index ["user_id", "submission_key"], name: "index_reimbursement_requests_on_user_id_and_submission_key", unique: true, where: "(submission_key IS NOT NULL)"
    t.index ["user_id"], name: "index_reimbursement_requests_on_user_id"
    t.check_constraint "request_type::text = 'campsite_registration'::text AND campground_id IS NOT NULL AND arrival_date IS NOT NULL AND checkout_date IS NOT NULL AND expense_date IS NULL AND description IS NULL OR request_type::text = 'club_expense'::text AND expense_date IS NOT NULL AND description IS NOT NULL AND campground_id IS NULL AND campsite_id IS NULL AND campsite_created_by_id IS NULL AND arrival_date IS NULL AND checkout_date IS NULL AND campsite_number IS NULL AND registration_number IS NULL", name: "reimbursement_request_details"
    t.check_constraint "request_type::text = 'club_expense'::text OR paid_to IS NULL", name: "only_club_expenses_have_paid_to"
  end

  create_table "reimbursement_subscriptions", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.string "inbox", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["inbox", "user_id"], name: "index_reimbursement_subscriptions_on_inbox_and_user_id", unique: true
    t.index ["user_id"], name: "index_reimbursement_subscriptions_on_user_id"
    t.check_constraint "inbox::text = ANY (ARRAY['campsite_review'::character varying, 'finance'::character varying, 'campsite_cancellation'::character varying]::text[])", name: "reimbursement_subscriptions_inbox"
  end

  create_table "resources", force: :cascade do |t|
    t.text "body"
    t.string "category", null: false
    t.datetime "created_at", null: false
    t.string "kind", null: false
    t.string "title", null: false
    t.datetime "updated_at", null: false
    t.string "url"
    t.bigint "user_id", null: false
    t.index ["category", "created_at"], name: "index_resources_on_category_and_created_at"
    t.index ["user_id"], name: "index_resources_on_user_id"
  end

  create_table "roles", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "name", null: false
    t.string "slug", null: false
    t.datetime "updated_at", null: false
    t.index ["slug"], name: "index_roles_on_slug", unique: true
  end

  create_table "site_settings", force: :cascade do |t|
    t.bigint "database_limit_bytes"
    t.datetime "created_at", null: false
    t.text "day_trip_safety_reminder", default: "Climbing is dangerous. Everyone is responsible for checking their own knots, belay setup, anchors, gear, and decisions at the crag.", null: false
    t.text "liability_warning", default: "Cragmont is not a teaching organization. It's a social base camp. We create shared spaces to connect with other climbers. We hope you'll exchange knowledge and learn from one another. However, Cragmont does not test or vet members. It's up to you to decide what knowledge is correct and what might lead to danger. If you are new to climbing, the best way to help with these decisions is to take classes from professional guides.", null: false
    t.datetime "updated_at", null: false
    t.string "payment_provider", default: "stripe", null: false
    t.string "paypal_card_mode"
    t.boolean "paypal_wallet_enabled", default: false, null: false
    t.boolean "paypal_venmo_enabled", default: false, null: false
    t.boolean "charge_member_processing_fee", default: false, null: false
    t.boolean "charge_non_member_processing_fee", default: false, null: false
    t.jsonb "whatsapp_subgroup_invites", default: {}, null: false
    t.check_constraint "payment_provider::text = ANY (ARRAY['stripe'::character varying, 'paypal'::character varying]::text[])", name: "site_settings_valid_payment_provider"
    t.check_constraint "paypal_card_mode::text = ANY (ARRAY['wallet'::character varying, 'guest'::character varying, 'advanced'::character varying]::text[])", name: "site_settings_valid_paypal_card_mode"
  end

  create_table "solid_cache_entries", force: :cascade do |t|
    t.binary "key", null: false
    t.binary "value", null: false
    t.datetime "created_at", null: false
    t.bigint "key_hash", null: false
    t.integer "byte_size", null: false
    t.index ["byte_size"], name: "index_solid_cache_entries_on_byte_size"
    t.index ["key_hash", "byte_size"], name: "index_solid_cache_entries_on_key_hash_and_byte_size"
    t.index ["key_hash"], name: "index_solid_cache_entries_on_key_hash", unique: true
  end

  create_table "solid_queue_blocked_executions", force: :cascade do |t|
    t.string "concurrency_key", null: false
    t.datetime "created_at", null: false
    t.datetime "expires_at", null: false
    t.bigint "job_id", null: false
    t.integer "priority", default: 0, null: false
    t.string "queue_name", null: false
    t.index ["concurrency_key", "priority", "job_id"], name: "index_solid_queue_blocked_executions_for_release"
    t.index ["expires_at", "concurrency_key"], name: "index_solid_queue_blocked_executions_for_maintenance"
    t.index ["job_id"], name: "index_solid_queue_blocked_executions_on_job_id", unique: true
  end

  create_table "solid_queue_claimed_executions", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.bigint "job_id", null: false
    t.bigint "process_id"
    t.index ["job_id"], name: "index_solid_queue_claimed_executions_on_job_id", unique: true
    t.index ["process_id", "job_id"], name: "index_solid_queue_claimed_executions_on_process_id_and_job_id"
  end

  create_table "solid_queue_failed_executions", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.text "error"
    t.bigint "job_id", null: false
    t.index ["job_id"], name: "index_solid_queue_failed_executions_on_job_id", unique: true
  end

  create_table "solid_queue_jobs", force: :cascade do |t|
    t.string "active_job_id"
    t.text "arguments"
    t.string "class_name", null: false
    t.string "concurrency_key"
    t.datetime "created_at", null: false
    t.datetime "finished_at"
    t.integer "priority", default: 0, null: false
    t.string "queue_name", null: false
    t.datetime "scheduled_at"
    t.datetime "updated_at", null: false
    t.index ["active_job_id"], name: "index_solid_queue_jobs_on_active_job_id"
    t.index ["class_name"], name: "index_solid_queue_jobs_on_class_name"
    t.index ["finished_at"], name: "index_solid_queue_jobs_on_finished_at"
    t.index ["queue_name", "finished_at"], name: "index_solid_queue_jobs_for_filtering"
    t.index ["scheduled_at", "finished_at"], name: "index_solid_queue_jobs_for_alerting"
  end

  create_table "solid_queue_pauses", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "queue_name", null: false
    t.index ["queue_name"], name: "index_solid_queue_pauses_on_queue_name", unique: true
  end

  create_table "solid_queue_processes", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "hostname"
    t.string "kind", null: false
    t.datetime "last_heartbeat_at", null: false
    t.text "metadata"
    t.string "name", null: false
    t.integer "pid", null: false
    t.bigint "supervisor_id"
    t.index ["last_heartbeat_at"], name: "index_solid_queue_processes_on_last_heartbeat_at"
    t.index ["name", "supervisor_id"], name: "index_solid_queue_processes_on_name_and_supervisor_id", unique: true
    t.index ["supervisor_id"], name: "index_solid_queue_processes_on_supervisor_id"
  end

  create_table "solid_queue_ready_executions", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.bigint "job_id", null: false
    t.integer "priority", default: 0, null: false
    t.string "queue_name", null: false
    t.index ["job_id"], name: "index_solid_queue_ready_executions_on_job_id", unique: true
    t.index ["priority", "job_id"], name: "index_solid_queue_poll_all"
    t.index ["queue_name", "priority", "job_id"], name: "index_solid_queue_poll_by_queue"
  end

  create_table "solid_queue_recurring_executions", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.bigint "job_id", null: false
    t.datetime "run_at", null: false
    t.string "task_key", null: false
    t.index ["job_id"], name: "index_solid_queue_recurring_executions_on_job_id", unique: true
    t.index ["task_key", "run_at"], name: "index_solid_queue_recurring_executions_on_task_key_and_run_at", unique: true
  end

  create_table "solid_queue_recurring_tasks", force: :cascade do |t|
    t.text "arguments"
    t.string "class_name"
    t.string "command", limit: 2048
    t.datetime "created_at", null: false
    t.text "description"
    t.string "key", null: false
    t.integer "priority", default: 0
    t.string "queue_name"
    t.string "schedule", null: false
    t.boolean "static", default: true, null: false
    t.datetime "updated_at", null: false
    t.index ["key"], name: "index_solid_queue_recurring_tasks_on_key", unique: true
    t.index ["static"], name: "index_solid_queue_recurring_tasks_on_static"
  end

  create_table "solid_queue_scheduled_executions", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.bigint "job_id", null: false
    t.integer "priority", default: 0, null: false
    t.string "queue_name", null: false
    t.datetime "scheduled_at", null: false
    t.index ["job_id"], name: "index_solid_queue_scheduled_executions_on_job_id", unique: true
    t.index ["scheduled_at", "priority", "job_id"], name: "index_solid_queue_dispatch_all"
  end

  create_table "solid_queue_semaphores", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.datetime "expires_at", null: false
    t.string "key", null: false
    t.datetime "updated_at", null: false
    t.integer "value", default: 1, null: false
    t.index ["expires_at"], name: "index_solid_queue_semaphores_on_expires_at"
    t.index ["key", "value"], name: "index_solid_queue_semaphores_on_key_and_value"
    t.index ["key"], name: "index_solid_queue_semaphores_on_key", unique: true
  end

  create_table "trip_details_email_recipients", force: :cascade do |t|
    t.string "campsite_label", null: false
    t.bigint "campsite_signup_id"
    t.datetime "created_at", null: false
    t.datetime "delivered_at"
    t.string "delivery_status", default: "pending", null: false
    t.string "email", null: false
    t.text "error_message"
    t.string "recipient_name", null: false
    t.bigint "trip_details_email_id", null: false
    t.datetime "updated_at", null: false
    t.bigint "user_id"
    t.index ["campsite_signup_id"], name: "idx_trip_details_recipients_on_signup_id"
    t.index ["delivery_status"], name: "idx_trip_details_recipients_on_delivery_status"
    t.index ["trip_details_email_id"], name: "idx_trip_details_recipients_on_email_id"
    t.index ["user_id"], name: "index_trip_details_email_recipients_on_user_id"
  end

  create_table "trip_details_email_templates", force: :cascade do |t|
    t.boolean "active", default: true, null: false
    t.string "area_key", null: false
    t.text "body_markdown", null: false
    t.datetime "created_at", null: false
    t.string "name", null: false
    t.string "subject_template", null: false
    t.datetime "updated_at", null: false
    t.index ["area_key"], name: "index_trip_details_email_templates_on_area_key"
    t.index ["name", "area_key"], name: "index_trip_details_email_templates_on_name_and_area_key", unique: true
  end

  create_table "trip_details_emails", force: :cascade do |t|
    t.text "body_markdown", null: false
    t.datetime "created_at", null: false
    t.text "rendered_html_snapshot"
    t.text "rendered_text_snapshot"
    t.datetime "sent_at"
    t.bigint "sent_by_id"
    t.string "status", default: "draft", null: false
    t.string "subject", null: false
    t.string "template_area_key_snapshot"
    t.string "template_name_snapshot"
    t.bigint "trip_details_email_template_id", null: false
    t.bigint "trip_id", null: false
    t.datetime "updated_at", null: false
    t.index ["sent_by_id"], name: "index_trip_details_emails_on_sent_by_id"
    t.index ["status"], name: "index_trip_details_emails_on_status"
    t.index ["trip_details_email_template_id"], name: "idx_trip_details_emails_on_template_id"
    t.index ["trip_id"], name: "index_trip_details_emails_on_trip_id", unique: true
  end

  create_table "trip_payment_requests", force: :cascade do |t|
    t.integer "amount_cents", default: 0, null: false
    t.datetime "canceled_at"
    t.bigint "canceled_by_id"
    t.datetime "checkout_expires_at"
    t.text "checkout_url"
    t.datetime "created_at", null: false
    t.bigint "created_by_id"
    t.string "currency", default: "usd", null: false
    t.string "email", null: false
    t.datetime "expires_at"
    t.string "first_name", null: false
    t.string "last_name", null: false
    t.datetime "paid_at"
    t.text "reason", null: false
    t.string "status", default: "pending", null: false
    t.string "stripe_checkout_session_id"
    t.string "stripe_payment_intent_id"
    t.bigint "trip_id", null: false
    t.datetime "updated_at", null: false
    t.index ["canceled_by_id"], name: "index_trip_payment_requests_on_canceled_by_id"
    t.index ["created_by_id"], name: "index_trip_payment_requests_on_created_by_id"
    t.index ["email"], name: "index_trip_payment_requests_on_email"
    t.index ["status"], name: "index_trip_payment_requests_on_status"
    t.index ["stripe_checkout_session_id"], name: "index_trip_payment_requests_on_stripe_session", unique: true, where: "(stripe_checkout_session_id IS NOT NULL)"
    t.index ["stripe_payment_intent_id"], name: "index_trip_payment_requests_on_stripe_payment_intent_id"
    t.index ["trip_id"], name: "index_trip_payment_requests_on_trip_id"
  end

  create_table "trip_readiness_completions", force: :cascade do |t|
    t.datetime "completed_at", null: false
    t.bigint "completed_by_id"
    t.datetime "created_at", null: false
    t.string "task_key", null: false
    t.bigint "trip_id", null: false
    t.datetime "updated_at", null: false
    t.index ["completed_by_id"], name: "index_trip_readiness_completions_on_completed_by_id"
    t.index ["trip_id", "task_key"], name: "index_trip_readiness_completions_on_trip_and_task", unique: true
    t.index ["trip_id"], name: "index_trip_readiness_completions_on_trip_id"
  end

  create_table "trip_reports", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.jsonb "draft", default: {}, null: false
    t.boolean "hidden", default: false, null: false
    t.bigint "last_edited_by_id"
    t.string "legacy_key"
    t.integer "lock_version", default: 0, null: false
    t.jsonb "published", default: {}, null: false
    t.datetime "published_at"
    t.bigint "trip_id"
    t.datetime "updated_at", null: false
    t.index ["last_edited_by_id"], name: "index_trip_reports_on_last_edited_by_id"
    t.index ["legacy_key"], name: "index_trip_reports_on_legacy_key", unique: true
    t.index ["trip_id"], name: "index_trip_reports_on_trip_id", unique: true
  end

  create_table "trips", force: :cascade do |t|
    t.boolean "auto_trip_report", default: true, null: false
    t.bigint "campsite_coordinator_id"
    t.text "carpool_meeting_spot"
    t.string "class_discount_amount"
    t.string "class_discount_code"
    t.string "class_discounted_price"
    t.boolean "class_offers_discount", default: false, null: false
    t.string "class_original_price"
    t.text "class_signup_url"
    t.text "climbing_types"
    t.integer "cost_cents", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "deleted_at"
    t.text "description"
    t.date "end_date", null: false
    t.time "end_time"
    t.datetime "first_published_at"
    t.bigint "group_campfire_campsite_id"
    t.string "group_fire_night"
    t.text "guide_book_url"
    t.text "late_arrival_instructions", default: "If you are running late here is the general area we'll be climbing at ...", null: false
    t.string "location", null: false
    t.string "meeting_location"
    t.text "meeting_location_url"
    t.time "meeting_time"
    t.datetime "members_only_until"
    t.text "mountain_project_url"
    t.string "name", null: false
    t.integer "participant_capacity", default: 0, null: false
    t.bigint "partner_company_id"
    t.text "photo_album_url"
    t.date "start_date", null: false
    t.string "status", default: "draft", null: false
    t.string "sun_exposure"
    t.string "trip_type", default: "camping", null: false
    t.datetime "updated_at", null: false
    t.text "weather_url"
    t.text "whatsapp_group"
    t.integer "camping_member_priority_days", default: 15, null: false
    t.integer "extra_night_fee_cents", default: 1000, null: false
    t.integer "first_two_nights_fee_cents", default: 3000, null: false
    t.integer "minor_extra_night_fee_cents", default: 500, null: false
    t.integer "minor_fee_cents", default: 1500, null: false
    t.integer "uncounted_minor_age_limit", default: 10, null: false
    t.index ["campsite_coordinator_id"], name: "index_trips_on_campsite_coordinator_id"
    t.index ["deleted_at"], name: "index_trips_on_deleted_at"
    t.index ["group_campfire_campsite_id"], name: "index_trips_on_group_campfire_campsite_id"
    t.index ["partner_company_id"], name: "index_trips_on_partner_company_id"
    t.index ["start_date"], name: "index_trips_on_start_date"
    t.index ["status"], name: "index_trips_on_status"
    t.index ["trip_type"], name: "index_trips_on_trip_type"
    t.check_constraint "camping_member_priority_days >= 0 AND camping_member_priority_days <= 365", name: "trips_camping_member_priority_days_range"
    t.check_constraint "first_two_nights_fee_cents >= 0 AND extra_night_fee_cents >= 0 AND minor_fee_cents >= 0 AND minor_extra_night_fee_cents >= 0", name: "trips_camping_fees_nonnegative"
    t.check_constraint "uncounted_minor_age_limit >= 0 AND uncounted_minor_age_limit <= 17", name: "trips_uncounted_minor_age_limit_range"
  end

  create_table "user_roles", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.bigint "role_id", null: false
    t.datetime "updated_at", null: false
    t.bigint "user_id", null: false
    t.index ["role_id"], name: "index_user_roles_on_role_id"
    t.index ["user_id", "role_id"], name: "index_user_roles_on_user_id_and_role_id", unique: true
    t.index ["user_id"], name: "index_user_roles_on_user_id"
  end

  create_table "users", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.boolean "default_password", default: false, null: false
    t.string "email"
    t.string "first_name", null: false
    t.string "last_name", null: false
    t.boolean "member", default: false, null: false
    t.string "password_digest"
    t.datetime "password_reset_sent_at"
    t.string "password_reset_token_digest"
    t.string "phone"
    t.datetime "updated_at", null: false
    t.string "payment_provider"
    t.string "paypal_card_mode"
    t.boolean "paypal_wallet_enabled", default: false, null: false
    t.boolean "paypal_venmo_enabled", default: false, null: false
    t.datetime "deleted_at"
    t.integer "session_version", default: 0, null: false
    t.string "directory_membership_status"
    t.string "club_email_group_signup"
    t.index ["deleted_at"], name: "index_users_on_deleted_at", where: "(deleted_at IS NOT NULL)"
    t.index "lower((email)::text)", name: "index_users_on_lower_email", unique: true, where: "((email IS NOT NULL) AND ((email)::text <> ''::text))"
    t.index ["password_reset_token_digest"], name: "index_users_on_password_reset_token_digest", unique: true
    t.check_constraint "payment_provider::text = ANY (ARRAY['stripe'::character varying, 'paypal'::character varying]::text[])", name: "users_valid_payment_provider"
    t.check_constraint "paypal_card_mode::text = ANY (ARRAY['wallet'::character varying, 'guest'::character varying, 'advanced'::character varying]::text[])", name: "users_valid_paypal_card_mode"
  end

  create_table "waiver_minors", force: :cascade do |t|
    t.integer "age", null: false
    t.datetime "created_at", null: false
    t.string "first_name", null: false
    t.string "last_name", null: false
    t.string "relationship", null: false
    t.datetime "updated_at", null: false
    t.bigint "waiver_id", null: false
    t.index ["age"], name: "index_waiver_minors_on_age"
    t.index ["waiver_id"], name: "index_waiver_minors_on_waiver_id"
  end

  create_table "waiver_resets", force: :cascade do |t|
    t.bigint "admin_id", null: false
    t.string "admin_name", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
  end

  create_table "waiver_supporting_documents", force: :cascade do |t|
    t.bigint "waiver_version_id", null: false
    t.bigint "uploader_id"
    t.string "uploader_name", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["waiver_version_id"], name: "index_waiver_supporting_documents_on_waiver_version_id"
  end

  create_table "waiver_versions", force: :cascade do |t|
    t.text "acknowledgement"
    t.jsonb "author_snapshots", default: [], null: false
    t.text "authors"
    t.datetime "created_at", null: false
    t.text "description"
    t.jsonb "lawyer_contacts", default: [], null: false
    t.text "lawyers"
    t.decimal "legal_cost", precision: 12, scale: 2
    t.integer "lock_version", default: 0, null: false
    t.integer "major", null: false
    t.integer "minor", null: false
    t.datetime "published_at"
    t.bigint "publisher_id"
    t.string "publisher_name"
    t.text "release"
    t.jsonb "reviewer_snapshots", default: [], null: false
    t.text "reviewers"
    t.datetime "updated_at", null: false
    t.index ["major", "minor"], name: "index_waiver_versions_on_major_and_minor", unique: true
    t.index ["major"], name: "one_draft_per_major", unique: true, where: "(published_at IS NULL)"
  end

  create_table "waivers", force: :cascade do |t|
    t.bigint "campsite_signup_id"
    t.datetime "created_at", null: false
    t.string "signer_email"
    t.bigint "signer_key", null: false
    t.bigint "trip_id"
    t.datetime "updated_at", null: false
    t.bigint "user_id"
    t.datetime "waiver_acknowledged_at"
    t.text "waiver_acknowledgement_text"
    t.string "waiver_acknowledgement_text_digest"
    t.string "waiver_ip_address"
    t.bigint "waiver_reset_id"
    t.string "waiver_signature_digest"
    t.datetime "waiver_signed_at", null: false
    t.string "waiver_signer_name"
    t.text "waiver_text"
    t.string "waiver_text_digest"
    t.string "waiver_type", null: false
    t.string "waiver_user_agent"
    t.bigint "waiver_version_id"
    t.integer "waiver_year", null: false
    t.index ["campsite_signup_id"], name: "index_waivers_on_campsite_signup_id"
    t.index ["signer_key"], name: "index_waivers_on_signer_key"
    t.index ["trip_id"], name: "index_waivers_on_trip_id"
    t.index ["user_id", "waiver_year"], name: "index_waivers_on_user_id_and_waiver_year"
    t.index ["user_id"], name: "index_waivers_on_user_id"
    t.index ["waiver_reset_id"], name: "index_waivers_on_waiver_reset_id"
    t.index ["waiver_signature_digest"], name: "index_waivers_on_waiver_signature_digest"
    t.index ["waiver_signed_at"], name: "index_waivers_on_waiver_signed_at"
    t.index ["waiver_text_digest"], name: "index_waivers_on_waiver_text_digest"
    t.index ["waiver_type"], name: "index_waivers_on_waiver_type"
    t.index ["waiver_version_id"], name: "index_waivers_on_waiver_version_id"
  end

  add_foreign_key "active_storage_attachments", "active_storage_blobs", column: "blob_id"
  add_foreign_key "active_storage_variant_records", "active_storage_blobs", column: "blob_id"
  add_foreign_key "campsite_acknowledgments", "campsites", on_delete: :cascade
  add_foreign_key "campsite_acknowledgments", "users", column: "payer_id", on_delete: :nullify
  add_foreign_key "campsite_acknowledgments", "users", on_delete: :cascade
  add_foreign_key "campsite_cancellations", "campsite_reimbursement_attempts", column: "reimbursement_attempt_id"
  add_foreign_key "campsite_cancellations", "campsites"
  add_foreign_key "campsite_cancellations", "users", column: "holder_id", on_delete: :nullify
  add_foreign_key "campsite_cancellations", "users", column: "requested_by_id", on_delete: :nullify
  add_foreign_key "campsite_cancellations", "users", column: "reviewed_by_id", on_delete: :nullify
  add_foreign_key "campsite_parking_spots", "campsite_signups", column: "assigned_campsite_signup_id"
  add_foreign_key "campsite_parking_spots", "campsites", on_delete: :cascade
  add_foreign_key "campsite_reimbursement_attempts", "campsite_reimbursements"
  add_foreign_key "campsite_reimbursement_attempts", "users", column: "initiated_by_id", on_delete: :nullify
  add_foreign_key "campsite_reimbursement_attempts", "users", column: "manual_sender_id", on_delete: :nullify
  add_foreign_key "campsite_reimbursement_attempts", "users", column: "recipient_id", on_delete: :nullify
  add_foreign_key "campsite_reimbursement_notices", "campsite_reimbursement_attempts"
  add_foreign_key "campsite_reimbursements", "campsites"
  add_foreign_key "campsite_reimbursements", "reimbursement_requests", on_delete: :nullify
  add_foreign_key "campsite_signup_minors", "campsite_signups"
  add_foreign_key "campsite_signup_payment_refunds", "campsite_signup_payments"
  add_foreign_key "campsite_signup_payment_refunds", "users", column: "refunded_by_id"
  add_foreign_key "campsite_signup_payments", "campsite_signups"
  add_foreign_key "campsite_signup_payments", "users", column: "created_by_id"
  add_foreign_key "campsite_signups", "campsite_signups", column: "guest_of_signup_id"
  add_foreign_key "campsite_signups", "campsites"
  add_foreign_key "campsite_signups", "trips"
  add_foreign_key "campsite_signups", "users"
  add_foreign_key "campsite_signups", "waivers"
  add_foreign_key "campsites", "campgrounds"
  add_foreign_key "campsites", "trips"
  add_foreign_key "campsites", "users", column: "registered_by_id"
  add_foreign_key "campsites", "users", column: "registration_reimbursed_by_id"
  add_foreign_key "campsites", "users", column: "registration_reimbursement_recorded_by_id"
  add_foreign_key "class_signups", "trips"
  add_foreign_key "class_signups", "users"
  add_foreign_key "climbing_partner_requests", "trips"
  add_foreign_key "climbing_partner_requests", "users"
  add_foreign_key "database_storage_alerts", "users", on_delete: :cascade
  add_foreign_key "day_trip_signup_minors", "day_trip_signups"
  add_foreign_key "day_trip_signups", "day_trip_signups", column: "guest_of_day_trip_signup_id"
  add_foreign_key "day_trip_signups", "trips"
  add_foreign_key "day_trip_signups", "users"
  add_foreign_key "help_request_replies", "help_requests"
  add_foreign_key "help_request_replies", "users"
  add_foreign_key "help_requests", "users"
  add_foreign_key "how_to_images", "how_tos"
  add_foreign_key "memory_samples", "memory_recordings", on_delete: :cascade
  add_foreign_key "payout_destinations", "users", on_delete: :cascade
  add_foreign_key "reimbursement_requests", "campgrounds"
  add_foreign_key "reimbursement_requests", "campsite_cancellations"
  add_foreign_key "reimbursement_requests", "campsites", on_delete: :nullify
  add_foreign_key "reimbursement_requests", "users"
  add_foreign_key "reimbursement_requests", "users", column: "campsite_created_by_id", on_delete: :nullify
  add_foreign_key "reimbursement_requests", "users", column: "denied_by_id", on_delete: :nullify
  add_foreign_key "reimbursement_requests", "users", column: "last_confirmed_by_id", on_delete: :nullify
  add_foreign_key "reimbursement_subscriptions", "users", on_delete: :cascade
  add_foreign_key "resources", "users"
  add_foreign_key "solid_queue_blocked_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "solid_queue_claimed_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "solid_queue_failed_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "solid_queue_ready_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "solid_queue_recurring_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "solid_queue_scheduled_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "trip_details_email_recipients", "campsite_signups", on_delete: :nullify
  add_foreign_key "trip_details_email_recipients", "trip_details_emails"
  add_foreign_key "trip_details_email_recipients", "users", on_delete: :nullify
  add_foreign_key "trip_details_emails", "trip_details_email_templates"
  add_foreign_key "trip_details_emails", "trips"
  add_foreign_key "trip_details_emails", "users", column: "sent_by_id"
  add_foreign_key "trip_payment_requests", "trips"
  add_foreign_key "trip_payment_requests", "users", column: "canceled_by_id"
  add_foreign_key "trip_payment_requests", "users", column: "created_by_id"
  add_foreign_key "trip_readiness_completions", "trips"
  add_foreign_key "trip_readiness_completions", "users", column: "completed_by_id"
  add_foreign_key "trip_reports", "trips"
  add_foreign_key "trip_reports", "users", column: "last_edited_by_id"
  add_foreign_key "trips", "campsites", column: "group_campfire_campsite_id"
  add_foreign_key "trips", "partner_companies"
  add_foreign_key "trips", "users", column: "campsite_coordinator_id"
  add_foreign_key "user_roles", "roles"
  add_foreign_key "user_roles", "users"
  add_foreign_key "waiver_minors", "waivers"
  add_foreign_key "waiver_supporting_documents", "waiver_versions"
  add_foreign_key "waivers", "campsite_signups", on_delete: :nullify
  add_foreign_key "waivers", "trips"
  add_foreign_key "waivers", "users"
  add_foreign_key "waivers", "waiver_resets"
  add_foreign_key "waivers", "waiver_versions"
end
