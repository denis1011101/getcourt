class PlayRequest < ApplicationRecord
  KINDS = %w[partner coach court slot].freeze
  THREADS_URL = %r{https?://(?:www\.)?threads\.(?:com|net)/(?:@[\w.]+/post/|share/)[\w-]+}i

  belongs_to :user
  belongs_to :game, optional: true
  has_many :responses, class_name: "PlayRequestResponse", dependent: :destroy

  normalizes :source_url, with: ->(value) { source_from(value) }
  normalizes :city, :skill_level, :description, :court_name, with: ->(value) { value.strip }

  validates :kind, inclusion: { in: KINDS }
  validates :sport, inclusion: { in: SportCatalog::SPORTS }
  validates :city, :description, :source_url, presence: true
  validates :city, :skill_level, :court_name, length: { maximum: 100 }
  validates :description, length: { maximum: 500 }

  scope :open, -> { where.not(published_at: nil).where(closed_at: nil) }

  def self.source_from(text)
    links = text.to_s.scan(THREADS_URL)
    link = links.find { |url| url.include?("/post/") } || links.first
    link&.sub(%r{\Ahttps?://[^/]+}i, "https://www.threads.com")
  end

  def self.known_city?(city_name)
    raw = city_name.to_s.strip
    normalized = City.normalize_name(raw)
    return false if raw.blank?

    LocationFilters::CITY_COUNTRY_OVERRIDES.keys.any? { |key| key.casecmp?(raw) || key.casecmp?(normalized.to_s) } ||
      City.where("LOWER(name) IN (?)", [ raw.downcase, normalized.to_s.downcase ].uniq).exists?
  end

  def open?
    published_at.present? && closed_at.nil?
  end

  def convertible?
    kind == "partner" && closed_at.nil?
  end

  def game_attributes
    skill = skill_level.presence
    known_skill = User::SKILL_LEVELS.include?(skill)
    comment = [ description, (skill unless known_skill) ].compact.join("\n").truncate(500)
    {
      sport: sport, date: proposed_date, time: proposed_time, court: matching_court,
      skill_level: (skill if known_skill), comment: comment, urgent_player_search: true
    }
  end

  private

  def matching_court
    return if court_name.blank?

    courts = Court.approved.where("name = :name OR LOWER(name) = :folded", name: court_name, folded: court_name.downcase)
      .where("LOWER(city_name) IN (?)", City.alias_names_for(City.normalize_name(city))).limit(2).to_a
    courts.first if courts.one?
  end
end
