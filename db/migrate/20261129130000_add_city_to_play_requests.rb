class AddCityToPlayRequests < ActiveRecord::Migration[8.1]
  def change
    add_reference :play_requests, :city, foreign_key: { on_delete: :nullify }
  end
end
