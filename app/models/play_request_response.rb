class PlayRequestResponse < ApplicationRecord
  belongs_to :play_request
  belongs_to :user

  normalizes :message, with: ->(value) { value.strip }

  validates :message, presence: true, length: { maximum: 500 }
end
