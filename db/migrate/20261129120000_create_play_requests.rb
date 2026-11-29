class CreatePlayRequests < ActiveRecord::Migration[8.1]
  def change
    create_table :play_requests do |t|
      t.references :user, null: false, index: false, foreign_key: { on_delete: :cascade }
      t.references :game, index: { unique: true }, foreign_key: { on_delete: :nullify }
      t.string :kind, null: false
      t.string :city, null: false
      t.string :sport, null: false
      t.string :skill_level
      t.text :description, null: false
      t.string :source_url, null: false
      t.date :proposed_date
      t.time :proposed_time
      t.string :court_name
      t.datetime :published_at
      t.datetime :closed_at
      t.timestamps

      t.index [ :user_id, :source_url ], unique: true
      t.index :published_at, where: "closed_at IS NULL"
    end

    create_table :play_request_responses do |t|
      t.references :play_request, null: false, index: false, foreign_key: { on_delete: :cascade }
      t.references :user, null: false, foreign_key: { on_delete: :cascade }
      t.text :message, null: false
      t.timestamps

      t.index [ :play_request_id, :user_id ], unique: true
    end
  end
end
