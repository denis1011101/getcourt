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

ActiveRecord::Schema[8.1].define(version: 2026_12_01_090000) do
  create_table "active_storage_attachments", force: :cascade do |t|
    t.string "name", null: false
    t.string "record_type", null: false
    t.integer "record_id", null: false
    t.integer "blob_id", null: false
    t.datetime "created_at", null: false
    t.index ["blob_id"], name: "index_active_storage_attachments_on_blob_id"
    t.index ["record_type", "record_id", "name", "blob_id"], name: "index_active_storage_attachments_uniqueness", unique: true
  end

  create_table "active_storage_blobs", force: :cascade do |t|
    t.string "key", null: false
    t.string "filename", null: false
    t.string "content_type"
    t.text "metadata"
    t.string "service_name", null: false
    t.bigint "byte_size", null: false
    t.string "checksum"
    t.datetime "created_at", null: false
    t.index ["key"], name: "index_active_storage_blobs_on_key", unique: true
  end

  create_table "active_storage_variant_records", force: :cascade do |t|
    t.integer "blob_id", null: false
    t.string "variation_digest", null: false
    t.index ["blob_id", "variation_digest"], name: "index_active_storage_variant_records_uniqueness", unique: true
  end

  create_table "ahoy_events", force: :cascade do |t|
    t.integer "visit_id"
    t.integer "user_id"
    t.string "name"
    t.json "properties"
    t.datetime "time"
    t.index ["name", "time"], name: "index_ahoy_events_on_name_and_time"
    t.index ["user_id"], name: "index_ahoy_events_on_user_id"
    t.index ["visit_id"], name: "index_ahoy_events_on_visit_id"
  end

  create_table "ahoy_visits", force: :cascade do |t|
    t.string "visit_token"
    t.string "visitor_token"
    t.integer "user_id"
    t.string "ip"
    t.text "user_agent"
    t.text "referrer"
    t.string "referring_domain"
    t.text "landing_page"
    t.string "browser"
    t.string "os"
    t.string "device_type"
    t.string "country"
    t.string "region"
    t.string "city"
    t.float "latitude"
    t.float "longitude"
    t.string "utm_source"
    t.string "utm_medium"
    t.string "utm_term"
    t.string "utm_content"
    t.string "utm_campaign"
    t.string "app_version"
    t.string "os_version"
    t.string "platform"
    t.datetime "started_at"
    t.index ["user_id"], name: "index_ahoy_visits_on_user_id"
    t.index ["visit_token"], name: "index_ahoy_visits_on_visit_token", unique: true
    t.index ["visitor_token"], name: "index_ahoy_visits_on_visitor_token"
  end

  create_table "api_tokens", force: :cascade do |t|
    t.integer "user_id", null: false
    t.string "token", null: false
    t.datetime "expires_at", null: false
    t.datetime "last_used_at"
    t.datetime "revoked_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["revoked_at", "expires_at"], name: "index_api_tokens_on_revoked_at_and_expires_at"
    t.index ["token"], name: "index_api_tokens_on_token", unique: true
    t.index ["user_id"], name: "index_api_tokens_on_user_id"
  end

  create_table "cities", force: :cascade do |t|
    t.integer "geoname_id"
    t.string "name"
    t.string "asciiname"
    t.string "country_code"
    t.decimal "latitude", precision: 10, scale: 6
    t.decimal "longitude", precision: 10, scale: 6
    t.integer "population"
    t.string "timezone"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "region"
    t.index ["country_code"], name: "index_cities_on_country_code"
    t.index ["geoname_id"], name: "index_cities_on_geoname_id", unique: true
    t.index ["name"], name: "index_cities_on_name"
    t.index ["timezone"], name: "index_cities_on_timezone"
  end

  create_table "coach_prebookings", force: :cascade do |t|
    t.integer "game_id", null: false
    t.integer "coach_id", null: false
    t.date "date", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["coach_id"], name: "index_coach_prebookings_on_coach_id"
    t.index ["game_id", "coach_id", "date"], name: "index_coach_prebookings_on_game_id_and_coach_id_and_date", unique: true
    t.index ["game_id"], name: "index_coach_prebookings_on_game_id"
  end

  create_table "court_photos", force: :cascade do |t|
    t.integer "court_id", null: false
    t.integer "user_id", null: false
    t.integer "reviewed_by_id"
    t.string "status", default: "pending", null: false
    t.datetime "reviewed_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["court_id", "status"], name: "index_court_photos_on_court_id_and_status"
    t.index ["court_id"], name: "index_court_photos_on_court_id"
    t.index ["reviewed_by_id"], name: "index_court_photos_on_reviewed_by_id"
    t.index ["user_id"], name: "index_court_photos_on_user_id"
  end

  create_table "court_ratings", force: :cascade do |t|
    t.integer "court_id", null: false
    t.integer "user_id", null: false
    t.integer "value", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["court_id", "user_id"], name: "index_court_ratings_on_court_id_and_user_id", unique: true
    t.index ["court_id"], name: "index_court_ratings_on_court_id"
    t.index ["user_id"], name: "index_court_ratings_on_user_id"
  end

  create_table "court_suggestions", force: :cascade do |t|
    t.integer "court_id", null: false
    t.integer "user_id", null: false
    t.json "payload", default: {}, null: false
    t.text "comment"
    t.string "status", default: "pending", null: false
    t.integer "reviewed_by_id"
    t.datetime "reviewed_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["court_id", "status"], name: "index_court_suggestions_on_court_id_and_status"
    t.index ["court_id", "user_id"], name: "index_unique_pending_court_suggestions", unique: true, where: "status = 'pending'"
    t.index ["court_id"], name: "index_court_suggestions_on_court_id"
    t.index ["reviewed_by_id"], name: "index_court_suggestions_on_reviewed_by_id"
    t.index ["user_id"], name: "index_court_suggestions_on_user_id"
  end

  create_table "courts", force: :cascade do |t|
    t.string "name"
    t.string "coordinates"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "user_id"
    t.string "contact_type"
    t.string "contact_value"
    t.string "moderation_status", default: "pending", null: false
    t.datetime "approved_at"
    t.string "city_name"
    t.string "sport"
    t.boolean "free", default: false, null: false
    t.boolean "outdoor", default: false, null: false
    t.boolean "indoor", default: false, null: false
    t.text "surfaces"
    t.string "street"
    t.boolean "sauna", default: false, null: false
    t.integer "ratings_count", default: 0, null: false
    t.decimal "ratings_average", precision: 3, scale: 2, default: "0.0", null: false
    t.integer "city_id"
    t.string "country_code", limit: 2
    t.index ["city_id"], name: "index_courts_on_city_id"
    t.index ["city_name"], name: "index_courts_on_city_name"
    t.index ["moderation_status"], name: "index_courts_on_moderation_status"
    t.index ["sport"], name: "index_courts_on_sport"
    t.index ["user_id"], name: "index_courts_on_user_id"
  end

  create_table "favorite_courts", force: :cascade do |t|
    t.integer "user_id", null: false
    t.integer "court_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["court_id"], name: "index_favorite_courts_on_court_id"
    t.index ["user_id", "court_id"], name: "index_favorite_courts_on_user_id_and_court_id", unique: true
    t.index ["user_id"], name: "index_favorite_courts_on_user_id"
  end

  create_table "featured_matches", force: :cascade do |t|
    t.string "tournament_label", null: false
    t.string "player_left_name", null: false
    t.string "player_left_flag"
    t.string "player_right_name", null: false
    t.string "player_right_flag"
    t.datetime "starts_at", null: false
    t.boolean "active", default: false, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "surface_label"
    t.integer "court_id"
    t.string "slug", null: false
    t.string "status", default: "scheduled", null: false
    t.text "result"
    t.text "description"
    t.string "photo_credit"
    t.string "photo_credit_url"
    t.integer "game_id"
    t.index ["active"], name: "index_featured_matches_on_active", unique: true, where: "active = 1"
    t.index ["court_id"], name: "index_featured_matches_on_court_id"
    t.index ["game_id"], name: "index_featured_matches_on_game_id"
    t.index ["slug"], name: "index_featured_matches_on_slug", unique: true
    t.index ["starts_at"], name: "index_featured_matches_on_starts_at"
  end

  create_table "game_media", force: :cascade do |t|
    t.integer "game_id", null: false
    t.integer "user_id", null: false
    t.datetime "hidden_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.boolean "show_in_feed", default: false, null: false
    t.string "title"
    t.index ["game_id"], name: "index_game_media_on_game_id"
    t.index ["hidden_at"], name: "index_game_media_on_hidden_at"
    t.index ["show_in_feed"], name: "index_game_media_on_show_in_feed"
    t.index ["user_id"], name: "index_game_media_on_user_id"
  end

  create_table "game_scoreboards", force: :cascade do |t|
    t.integer "game_id", null: false
    t.integer "user_id", null: false
    t.string "status", default: "live", null: false
    t.json "settings", default: {}, null: false
    t.json "team_a", default: {}, null: false
    t.json "team_b", default: {}, null: false
    t.json "actions", default: [], null: false
    t.datetime "finished_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["game_id"], name: "index_game_scoreboards_on_game_id"
    t.index ["game_id"], name: "index_game_scoreboards_one_live_per_game", unique: true, where: "status = 'live'"
    t.index ["user_id"], name: "index_game_scoreboards_on_user_id"
  end

  create_table "game_training_blocks", force: :cascade do |t|
    t.integer "game_id", null: false
    t.integer "training_block_id", null: false
    t.integer "position", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["game_id", "training_block_id"], name: "index_game_training_blocks_on_game_id_and_training_block_id", unique: true
    t.index ["game_id"], name: "index_game_training_blocks_on_game_id"
    t.index ["training_block_id"], name: "index_game_training_blocks_on_training_block_id"
  end

  create_table "games", force: :cascade do |t|
    t.date "date"
    t.time "time"
    t.integer "court_id"
    t.integer "user_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.boolean "recurring", default: false, null: false
    t.integer "occurrences_per_week", default: 1, null: false
    t.time "time2"
    t.text "times", default: "[]", null: false
    t.boolean "with_coach", default: false, null: false
    t.date "last_participations_reset_at"
    t.integer "players_count", default: 4
    t.string "sport"
    t.string "skill_level"
    t.boolean "prebooking_enabled", default: false, null: false
    t.string "post_game_stats_reminder_job_id"
    t.integer "tournament_id"
    t.boolean "urgent_player_search", default: false, null: false
    t.integer "duration_minutes"
    t.string "threads_post_id"
    t.datetime "threads_posted_at"
    t.string "surface"
    t.string "environment"
    t.text "comment"
    t.integer "coach_id"
    t.string "coach_invitation_status"
    t.string "kind", default: "game", null: false
    t.integer "second_coach_id"
    t.string "second_coach_invitation_status"
    t.text "recurrence_days"
    t.text "occurrence_dates"
    t.boolean "recurring_monthly", default: false, null: false
    t.date "ends_on"
    t.boolean "release_court_on_reset", default: false, null: false
    t.boolean "reset_lineup", default: true, null: false
    t.string "guest_coach_name"
    t.index ["coach_id"], name: "index_games_on_coach_id"
    t.index ["court_id"], name: "index_games_on_court_id"
    t.index ["ends_on"], name: "index_games_on_ends_on"
    t.index ["kind"], name: "index_games_on_kind"
    t.index ["prebooking_enabled"], name: "index_games_on_prebooking_enabled"
    t.index ["recurring"], name: "index_games_on_recurring"
    t.index ["second_coach_id"], name: "index_games_on_second_coach_id"
    t.index ["tournament_id"], name: "index_games_on_tournament_id"
    t.index ["urgent_player_search"], name: "index_games_on_urgent_player_search"
    t.index ["user_id"], name: "index_games_on_user_id"
    t.index ["with_coach"], name: "index_games_on_with_coach"
  end

  create_table "matches", force: :cascade do |t|
    t.integer "user_id", null: false
    t.integer "opponent_id"
    t.integer "game_id"
    t.string "mode", null: false
    t.string "outcome", null: false
    t.string "surface"
    t.string "score"
    t.datetime "played_at", null: false
    t.json "stats", default: {}, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["game_id"], name: "index_matches_on_game_id"
    t.index ["opponent_id"], name: "index_matches_on_opponent_id"
    t.index ["user_id", "mode", "played_at"], name: "index_matches_on_user_id_and_mode_and_played_at"
    t.index ["user_id", "played_at"], name: "index_matches_on_user_id_and_played_at"
    t.index ["user_id"], name: "index_matches_on_user_id"
  end

  create_table "occurrence_settings", force: :cascade do |t|
    t.integer "game_id", null: false
    t.date "date", null: false
    t.string "kind"
    t.boolean "with_coach"
    t.integer "coach_id"
    t.integer "second_coach_id"
    t.string "guest_coach_name"
    t.integer "court_id"
    t.boolean "without_court", default: false, null: false
    t.integer "players_count"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["coach_id"], name: "index_occurrence_settings_on_coach_id"
    t.index ["court_id"], name: "index_occurrence_settings_on_court_id"
    t.index ["game_id", "date"], name: "index_occurrence_settings_on_game_id_and_date", unique: true
    t.index ["game_id"], name: "index_occurrence_settings_on_game_id"
    t.index ["second_coach_id"], name: "index_occurrence_settings_on_second_coach_id"
  end

  create_table "outreach_contacts", force: :cascade do |t|
    t.string "email", null: false
    t.string "name"
    t.datetime "sent_at"
    t.datetime "unsubscribed_at"
    t.datetime "reserved_at"
    t.integer "attempts", default: 0, null: false
    t.string "last_error"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["email"], name: "index_outreach_contacts_on_email", unique: true
    t.index ["reserved_at"], name: "index_outreach_contacts_on_reserved_at"
    t.index ["sent_at", "unsubscribed_at", "attempts", "reserved_at"], name: "idx_on_sent_at_unsubscribed_at_attempts_reserved_at_1343e8c30a"
  end

  create_table "participations", force: :cascade do |t|
    t.integer "user_id"
    t.integer "game_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "status", default: "approved", null: false
    t.datetime "approved_at"
    t.string "guest_name"
    t.index ["game_id"], name: "index_participations_on_game_id"
    t.index ["user_id", "game_id"], name: "index_participations_on_user_and_game", unique: true
    t.index ["user_id"], name: "index_participations_on_user_id"
  end

  create_table "play_request_responses", force: :cascade do |t|
    t.integer "play_request_id", null: false
    t.integer "user_id", null: false
    t.text "message", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["play_request_id", "user_id"], name: "index_play_request_responses_on_play_request_id_and_user_id", unique: true
    t.index ["user_id"], name: "index_play_request_responses_on_user_id"
  end

  create_table "play_requests", force: :cascade do |t|
    t.integer "user_id", null: false
    t.integer "game_id"
    t.string "kind", null: false
    t.string "city", null: false
    t.string "sport", null: false
    t.string "skill_level"
    t.text "description", null: false
    t.string "source_url", null: false
    t.date "proposed_date"
    t.time "proposed_time"
    t.string "court_name"
    t.datetime "published_at"
    t.datetime "closed_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "city_id"
    t.index ["city_id"], name: "index_play_requests_on_city_id"
    t.index ["game_id"], name: "index_play_requests_on_game_id", unique: true
    t.index ["published_at"], name: "index_play_requests_on_published_at", where: "closed_at IS NULL"
    t.index ["user_id", "source_url"], name: "index_play_requests_on_user_id_and_source_url", unique: true
  end

  create_table "player_statistic_entries", force: :cascade do |t|
    t.integer "user_id", null: false
    t.integer "game_id"
    t.integer "actor_id", null: false
    t.string "source", default: "telegram", null: false
    t.json "data", default: {}, null: false
    t.datetime "recorded_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["actor_id"], name: "index_player_statistic_entries_on_actor_id"
    t.index ["game_id"], name: "index_player_statistic_entries_on_game_id"
    t.index ["user_id", "game_id", "source"], name: "index_ps_entries_on_user_game_source", unique: true
    t.index ["user_id"], name: "index_player_statistic_entries_on_user_id"
  end

  create_table "player_statistics", force: :cascade do |t|
    t.integer "user_id", null: false
    t.float "singles_hours"
    t.float "doubles_hours"
    t.integer "singles_sessions"
    t.integer "doubles_sessions"
    t.integer "singles_games"
    t.integer "doubles_games"
    t.integer "singles_wins"
    t.integer "singles_losses"
    t.integer "doubles_wins"
    t.integer "doubles_losses"
    t.integer "aces"
    t.integer "double_faults"
    t.float "first_serve_percent"
    t.float "singles_rating"
    t.float "doubles_rating"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "individual_training"
    t.integer "group_training"
    t.integer "break_points_saved"
    t.integer "break_points_converted"
    t.integer "winners"
    t.integer "unforced_errors"
    t.integer "net_points_won"
    t.integer "service_points_won"
    t.integer "return_points_won"
    t.integer "return_games_won"
    t.integer "games_won_total"
    t.datetime "stats_reset_at"
    t.index ["user_id"], name: "index_player_statistics_on_user_id"
  end

  create_table "prebooking_cancellations", force: :cascade do |t|
    t.integer "game_id", null: false
    t.date "date", null: false
    t.integer "user_id", null: false
    t.datetime "cancelled_at", default: -> { "CURRENT_TIMESTAMP" }, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["game_id", "date"], name: "index_prebooking_cancellations_on_game_id_and_date", unique: true
    t.index ["game_id"], name: "index_prebooking_cancellations_on_game_id"
    t.index ["user_id"], name: "index_prebooking_cancellations_on_user_id"
  end

  create_table "prebookings", force: :cascade do |t|
    t.integer "game_id", null: false
    t.date "date", null: false
    t.integer "slot_index", null: false
    t.integer "user_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "status", default: "approved", null: false
    t.datetime "approved_at"
    t.index ["game_id", "date", "slot_index"], name: "index_prebookings_on_game_date_slot", unique: true
    t.index ["game_id"], name: "index_prebookings_on_game_id"
    t.index ["user_id"], name: "index_prebookings_on_user_id"
  end

  create_table "social_posts", force: :cascade do |t|
    t.string "network", null: false
    t.string "kind", null: false
    t.string "dedup_key", null: false
    t.string "external_post_id"
    t.datetime "posted_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["network", "kind", "dedup_key"], name: "index_social_posts_on_network_and_kind_and_dedup_key", unique: true
    t.index ["network", "kind", "posted_at"], name: "index_social_posts_on_network_and_kind_and_posted_at"
  end

  create_table "telegram_channels", force: :cascade do |t|
    t.string "username", null: false
    t.string "url"
    t.string "title"
    t.bigint "last_message_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["username"], name: "index_telegram_channels_on_username", unique: true
  end

  create_table "telegram_posts", force: :cascade do |t|
    t.integer "telegram_channel_id", null: false
    t.bigint "message_id", null: false
    t.text "text"
    t.json "extra", default: {}
    t.datetime "published_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.text "text_en"
    t.index ["published_at"], name: "index_telegram_posts_on_published_at"
    t.index ["telegram_channel_id", "message_id"], name: "index_telegram_posts_on_telegram_channel_id_and_message_id", unique: true
    t.index ["telegram_channel_id"], name: "index_telegram_posts_on_telegram_channel_id"
  end

  create_table "tournament_courts", force: :cascade do |t|
    t.integer "tournament_id", null: false
    t.integer "court_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["court_id"], name: "index_tournament_courts_on_court_id"
    t.index ["tournament_id"], name: "index_tournament_courts_on_tournament_id"
  end

  create_table "tournament_dates", force: :cascade do |t|
    t.integer "tournament_id", null: false
    t.date "date"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["tournament_id"], name: "index_tournament_dates_on_tournament_id"
  end

  create_table "tournament_matches", force: :cascade do |t|
    t.integer "tournament_id", null: false
    t.integer "player_a_id", null: false
    t.integer "player_b_id", null: false
    t.integer "player_a2_id"
    t.integer "player_b2_id"
    t.string "score"
    t.string "result"
    t.datetime "played_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["player_a2_id"], name: "index_tournament_matches_on_player_a2_id"
    t.index ["player_a_id"], name: "index_tournament_matches_on_player_a_id"
    t.index ["player_b2_id"], name: "index_tournament_matches_on_player_b2_id"
    t.index ["player_b_id"], name: "index_tournament_matches_on_player_b_id"
    t.index ["tournament_id", "player_a_id", "player_b_id"], name: "index_tournament_matches_on_players"
    t.index ["tournament_id"], name: "index_tournament_matches_on_tournament_id"
  end

  create_table "tournament_participants", force: :cascade do |t|
    t.integer "tournament_id", null: false
    t.integer "user_id", null: false
    t.string "name"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "status", default: "approved", null: false
    t.datetime "approved_at"
    t.index ["status"], name: "index_tournament_participants_on_status"
    t.index ["tournament_id", "user_id"], name: "index_tournament_participants_on_tournament_and_user", unique: true
    t.index ["tournament_id"], name: "index_tournament_participants_on_tournament_id"
    t.index ["user_id"], name: "index_tournament_participants_on_user_id"
  end

  create_table "tournaments", force: :cascade do |t|
    t.integer "players_count"
    t.string "format"
    t.date "start_date"
    t.date "end_date"
    t.integer "user_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "name"
    t.json "bracket_data", default: {}
    t.integer "selected_variant"
    t.integer "games_count"
    t.time "time"
    t.string "tournament_type", default: "bracket", null: false
    t.index ["tournament_type"], name: "index_tournaments_on_tournament_type"
    t.index ["user_id"], name: "index_tournaments_on_user_id"
  end

  create_table "training_blocks", force: :cascade do |t|
    t.integer "user_id", null: false
    t.string "title", null: false
    t.text "description"
    t.integer "duration_minutes"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.boolean "shared", default: false, null: false
    t.json "diagram", default: {}, null: false
    t.string "video_url"
    t.index ["shared"], name: "index_training_blocks_on_shared"
    t.index ["user_id", "title"], name: "index_training_blocks_on_user_id_and_title", unique: true
    t.index ["user_id"], name: "index_training_blocks_on_user_id"
  end

  create_table "training_plan_proposals", force: :cascade do |t|
    t.integer "game_id", null: false
    t.integer "user_id", null: false
    t.string "status", default: "pending", null: false
    t.string "mode", default: "vote", null: false
    t.text "comment"
    t.json "training_block_ids", default: [], null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["game_id", "status"], name: "index_training_plan_proposals_on_game_id_and_status"
    t.index ["game_id"], name: "index_training_plan_proposals_on_game_id"
    t.index ["user_id"], name: "index_training_plan_proposals_on_user_id"
  end

  create_table "training_plan_votes", force: :cascade do |t|
    t.integer "training_plan_proposal_id", null: false
    t.integer "user_id", null: false
    t.boolean "in_favor", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["training_plan_proposal_id", "user_id"], name: "index_training_plan_votes_on_proposal_and_voter", unique: true
    t.index ["training_plan_proposal_id"], name: "index_training_plan_votes_on_training_plan_proposal_id"
    t.index ["user_id"], name: "index_training_plan_votes_on_user_id"
  end

  create_table "translation_caches", force: :cascade do |t|
    t.string "text_hash", null: false
    t.text "text_en", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["text_hash"], name: "index_translation_caches_on_text_hash", unique: true
  end

  create_table "users", force: :cascade do |t|
    t.string "name"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "email"
    t.boolean "admin", default: false, null: false
    t.string "telegram_username"
    t.bigint "telegram_chat_id"
    t.string "telegram_registration_token"
    t.string "skill_level"
    t.boolean "coach"
    t.text "preferred_sports"
    t.json "skill_levels", default: {}, null: false
    t.string "login_code"
    t.datetime "login_code_sent_at"
    t.string "login_via"
    t.boolean "require_verification", default: false, null: false
    t.string "preferred_login_via"
    t.string "registration_source", default: "email", null: false
    t.boolean "telegram_generated_email", default: false, null: false
    t.string "timezone", default: "Asia/Yekaterinburg"
    t.string "city_name"
    t.boolean "notify_nearby", default: true, null: false
    t.string "telegram_locale"
    t.datetime "onboarded_at"
    t.text "about_me"
    t.text "court_preferences_note"
    t.string "notification_channel"
    t.string "locale"
    t.json "recent_invite_handles", default: [], null: false
    t.integer "merged_into_id"
    t.datetime "merged_at"
    t.datetime "onboarding_dismissed_at"
    t.datetime "email_verified_at"
    t.integer "city_id"
    t.index ["city_id"], name: "index_users_on_city_id"
    t.index ["email"], name: "index_users_on_email", unique: true, where: "email IS NOT NULL"
    t.index ["login_code"], name: "index_users_on_login_code"
    t.index ["merged_into_id"], name: "index_users_on_merged_into_id"
    t.index ["registration_source"], name: "index_users_on_registration_source"
    t.index ["skill_level"], name: "index_users_on_skill_level"
    t.index ["telegram_chat_id"], name: "index_users_on_telegram_chat_id_unique", unique: true
    t.index ["telegram_registration_token"], name: "index_users_on_telegram_registration_token", unique: true
    t.index ["telegram_username"], name: "index_users_on_telegram_username"
  end

  add_foreign_key "active_storage_attachments", "active_storage_blobs", column: "blob_id"
  add_foreign_key "active_storage_variant_records", "active_storage_blobs", column: "blob_id"
  add_foreign_key "api_tokens", "users"
  add_foreign_key "coach_prebookings", "games"
  add_foreign_key "coach_prebookings", "users", column: "coach_id"
  add_foreign_key "court_photos", "courts"
  add_foreign_key "court_photos", "users"
  add_foreign_key "court_photos", "users", column: "reviewed_by_id"
  add_foreign_key "court_ratings", "courts"
  add_foreign_key "court_ratings", "users"
  add_foreign_key "court_suggestions", "courts"
  add_foreign_key "court_suggestions", "users"
  add_foreign_key "court_suggestions", "users", column: "reviewed_by_id"
  add_foreign_key "courts", "cities", on_delete: :nullify
  add_foreign_key "courts", "users"
  add_foreign_key "favorite_courts", "courts"
  add_foreign_key "favorite_courts", "users"
  add_foreign_key "featured_matches", "courts"
  add_foreign_key "featured_matches", "games"
  add_foreign_key "game_media", "games"
  add_foreign_key "game_media", "users"
  add_foreign_key "game_scoreboards", "games"
  add_foreign_key "game_scoreboards", "users"
  add_foreign_key "game_training_blocks", "games"
  add_foreign_key "game_training_blocks", "training_blocks"
  add_foreign_key "games", "courts"
  add_foreign_key "games", "tournaments"
  add_foreign_key "games", "users"
  add_foreign_key "games", "users", column: "coach_id"
  add_foreign_key "games", "users", column: "second_coach_id"
  add_foreign_key "matches", "games"
  add_foreign_key "matches", "users"
  add_foreign_key "matches", "users", column: "opponent_id"
  add_foreign_key "occurrence_settings", "courts"
  add_foreign_key "occurrence_settings", "games"
  add_foreign_key "occurrence_settings", "users", column: "coach_id"
  add_foreign_key "occurrence_settings", "users", column: "second_coach_id"
  add_foreign_key "participations", "games"
  add_foreign_key "participations", "users"
  add_foreign_key "play_request_responses", "play_requests", on_delete: :cascade
  add_foreign_key "play_request_responses", "users", on_delete: :cascade
  add_foreign_key "play_requests", "cities", on_delete: :nullify
  add_foreign_key "play_requests", "games", on_delete: :nullify
  add_foreign_key "play_requests", "users", on_delete: :cascade
  add_foreign_key "player_statistic_entries", "games"
  add_foreign_key "player_statistic_entries", "users"
  add_foreign_key "player_statistic_entries", "users", column: "actor_id"
  add_foreign_key "player_statistics", "users"
  add_foreign_key "prebooking_cancellations", "games"
  add_foreign_key "prebooking_cancellations", "users"
  add_foreign_key "prebookings", "games"
  add_foreign_key "prebookings", "users"
  add_foreign_key "telegram_posts", "telegram_channels"
  add_foreign_key "tournament_courts", "courts"
  add_foreign_key "tournament_courts", "tournaments"
  add_foreign_key "tournament_dates", "tournaments"
  add_foreign_key "tournament_matches", "tournaments"
  add_foreign_key "tournament_matches", "users", column: "player_a2_id"
  add_foreign_key "tournament_matches", "users", column: "player_a_id"
  add_foreign_key "tournament_matches", "users", column: "player_b2_id"
  add_foreign_key "tournament_matches", "users", column: "player_b_id"
  add_foreign_key "tournament_participants", "tournaments"
  add_foreign_key "tournament_participants", "users"
  add_foreign_key "tournaments", "users"
  add_foreign_key "training_blocks", "users"
  add_foreign_key "training_plan_proposals", "games"
  add_foreign_key "training_plan_proposals", "users"
  add_foreign_key "training_plan_votes", "training_plan_proposals"
  add_foreign_key "training_plan_votes", "users"
  add_foreign_key "users", "cities", on_delete: :nullify
  add_foreign_key "users", "users", column: "merged_into_id"
end
