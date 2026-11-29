class User < ApplicationRecord
  before_validation :normalize_email, :set_default_notification_channel
  before_validation :set_default_registration_source, on: :create

  has_one :player_statistic, dependent: :destroy
  belongs_to :merged_into, class_name: "User", optional: true
  has_many :merged_users, class_name: "User", foreign_key: :merged_into_id, dependent: :nullify, inverse_of: :merged_into
  after_create :ensure_player_statistic

  # Город справочника рядом со строковым city_name: явный выбор в профиле или
  # строгое разрешение (ResolveUserCityJob). Пустая связь — город не определён.
  belongs_to :city, optional: true
  before_save :forget_stale_city, if: -> { will_save_change_to_city_name? && !will_save_change_to_city_id? }

  # Accounts merged into another one stay in the table for history, but must not
  # show up anywhere people are listed or picked.
  scope :not_merged, -> { where(merged_at: nil) }

  # People we can offer in a picker: those with a name, plus those who came from
  # the bot and have only a @nick.
  scope :identifiable, -> { where.not(name: [ nil, "" ]).or(where.not(telegram_username: [ nil, "" ])) }

  # Ordered by the label the picker shows (see ApplicationHelper#user_display_label),
  # so the list reads in the order it looks.
  scope :by_display_label, -> {
    order(Arel.sql("LOWER(COALESCE(NULLIF(users.name, ''), users.telegram_username, users.email))"))
  }

  # Подсказки для поля выбора игрока: по первым буквам имени, @ника или почты.
  # Фильтруем в Ruby, а не через LIKE: lower() в SQLite складывает регистр
  # только у латиницы, и «денис» не находил бы «Денис». Людей в базе десятки,
  # так что перебор дешевле, чем тащить ICU. Совпадения с начала слова идут
  # первыми — их и ждут, набирая первые буквы.
  def self.search_pickable(query, limit: 10)
    q = query.to_s.strip.downcase.delete_prefix("@")
    return [] if q.empty?

    matches = not_merged.identifiable.by_display_label.filter_map do |user|
      terms = user.picker_terms
      next unless terms.any? { |term| term.include?(q) }

      [ terms.any? { |term| term.start_with?(q) || term.split(/[\s._-]+/).any? { |word| word.start_with?(q) } } ? 0 : 1, user ]
    end
    matches.sort_by.with_index { |(rank, _user), index| [ rank, index ] }.map(&:last).first(limit)
  end

  # Всё, по чему человека ищут в подсказках, в нижнем регистре.
  def picker_terms
    [ name, User.normalize_telegram_username(telegram_username), email ].compact_blank.map(&:downcase)
  end

  SKILL_LEVELS = %w[beginner intermediate advanced pro].freeze
  # Примерное соответствие шкале NTRP со страницы /ntrp-level-guide.
  SKILL_LEVEL_NTRP = { "beginner" => "1.0–3.0", "intermediate" => "3.5–4.0", "advanced" => "4.5–5.0", "pro" => "5.5+" }.freeze

  # "Intermediate (NTRP 3.5–4.0)"; неизвестное значение (свободный текст) возвращаем как есть.
  def self.skill_level_label(level)
    key = level.to_s.strip
    return key unless SKILL_LEVEL_NTRP.key?(key)

    "#{key.titleize} (NTRP #{SKILL_LEVEL_NTRP[key]})"
  end
  SPORTS = SportCatalog::SPORTS

  TIMEZONES = (
    TZInfo::Timezone.all_identifiers + ActiveSupport::TimeZone.all.map(&:name)
  ).uniq.freeze

  # generate one-time login code and remember send time/method
  def generate_login_code!(via: "email")
    # 4-digit numeric one-time code (uniform 0000..9999)
    code = format("%04d", SecureRandom.random_number(10_000))
    update_columns(login_code: code, login_code_sent_at: Time.current, login_via: via.to_s)
    code
  end

  # valid only for X minutes
  def valid_login_code?(code, ttl_minutes: 15)
    return false if login_code.blank? || login_code_sent_at.blank?
    return false if Time.current > (login_code_sent_at + ttl_minutes.minutes)
    ActiveSupport::SecurityUtils.secure_compare(login_code.to_s, code.to_s)
  end

  def clear_login_code!
    update_columns(login_code: nil, login_code_sent_at: nil, login_via: nil)
  end

  # store preferred_sports as JSON array in a text column, default empty array
  attribute :preferred_sports, :json, default: []
  attribute :skill_levels, :json, default: {}
  attribute :timezone, :string
  attribute :telegram_locale, :string
  attribute :recent_invite_handles, :json, default: []

  RECENT_INVITE_LISTS_LIMIT = 5

  TELEGRAM_LOCALES = %w[ru en es].freeze
  WEB_LOCALES = %w[en es ru].freeze
  NOTIFICATION_CHANNELS = %w[email telegram].freeze

  validates :telegram_locale, inclusion: { in: TELEGRAM_LOCALES }, allow_blank: true
  validates :locale, inclusion: { in: WEB_LOCALES }, allow_blank: true
  validates :notification_channel, inclusion: { in: NOTIFICATION_CHANNELS }

  # возвращает уровень для спорта (строка или nil)
  def skill_level_for(sport)
    skill_levels.to_h[sport]
  end

  def set_skill_level_for(sport, level)
    s = skill_levels.to_h
    if level.present?
      s[sport] = level
    else
      s.delete(sport)
    end
    update_column(:skill_levels, s)
  end

  def skill_level_display_for(sport)
    skill_level_for(sport).presence && self.class.skill_level_label(skill_level_for(sport))
  end

  # валидации (опционально)
  validate :skill_levels_values_valid

  has_many :games
  has_many :coached_games, class_name: "Game", foreign_key: :coach_id, dependent: :nullify, inverse_of: :coach
  has_many :second_coached_games, class_name: "Game", foreign_key: :second_coach_id, dependent: :nullify, inverse_of: :second_coach
  has_many :coach_prebookings, foreign_key: :coach_id, dependent: :destroy, inverse_of: :coach
  # Библиотека блоков тренировок принадлежит тренеру и уходит вместе с ним.
  has_many :training_blocks, dependent: :destroy
  has_many :training_plan_proposals, dependent: :destroy
  # Токены к MCP-серверу уходят вместе с аккаунтом: доступ выдан человеку.
  has_many :api_tokens, dependent: :destroy
  has_many :training_plan_votes, dependent: :destroy
  has_many :participations
  has_many :favorite_court_links, class_name: "FavoriteCourt", dependent: :destroy
  has_many :court_ratings, dependent: :destroy
  has_many :court_suggestions, dependent: :destroy
  has_many :reviewed_court_suggestions, class_name: "CourtSuggestion", foreign_key: :reviewed_by_id, dependent: :nullify, inverse_of: :reviewed_by
  has_many :court_photos, dependent: :destroy
  has_many :reviewed_court_photos, class_name: "CourtPhoto", foreign_key: :reviewed_by_id, dependent: :nullify, inverse_of: :reviewed_by
  has_many :favorite_courts, through: :favorite_court_links, source: :court

  validates :email, presence: true, uniqueness: { case_sensitive: false }
  validates :telegram_username, format: { with: /\A@?[\w\d_]{5,32}\z/, message: "is invalid" }, allow_blank: true
  validates :telegram_chat_id, uniqueness: true, allow_nil: true
  validates :skill_level, inclusion: { in: SKILL_LEVELS }, allow_nil: true
  validates :timezone, inclusion: { in: TIMEZONES }, allow_blank: true

  # return stored timezone or default (Yekaterinburg)
  def timezone_or_default
    read_attribute(:timezone).presence || "Asia/Yekaterinburg"
  end

  def admin?
    admin == true
  end

  # Обычный вход по email кода не требует, поэтому «залогинен» само по себе не
  # значит «это его почта». Подтверждением считаем введённый код с письма или
  # привязанный телеграм — без этого оценки кортов накрутить слишком легко.
  def verified?
    email_verified_at.present? || telegram_chat_id.present?
  end

  def verify_email!
    update_columns(email_verified_at: Time.current) if email_verified_at.blank?
  end

  def skill_level_display
    skill_level.presence && self.class.skill_level_label(skill_level)
  end

  def coach?
    self.coach == true
  end

  ONBOARDING_DISMISS_DURATION = 1.week

  # The newcomer checklist on the homepage: kept server-side on purpose, so closing
  # it on a laptop doesn't bring it back on a phone. Reappears after a week if still incomplete.
  def onboarding_dismissed?
    onboarding_dismissed_at.present? && onboarding_dismissed_at > ONBOARDING_DISMISS_DURATION.ago
  end

  def dismiss_onboarding!
    update_column(:onboarding_dismissed_at, Time.current)
  end

  # keep the latest invite lists handy, so the same group can be invited again in one click
  def remember_invite_handles(handles)
    handles = handles.map(&:to_s).uniq
    return if handles.empty?

    others = recent_invite_handles.to_a.reject { |list| list.sort == handles.sort }
    update_column(:recent_invite_handles, [ handles ] + others.first(RECENT_INVITE_LISTS_LIMIT - 1))
  end

  RECENT_PICKS_LIMIT = 5

  # Кого я недавно записывал в свои игры и предзаписи — их в один тап
  # записывают снова. Свежие первыми; except — кто уже записан.
  def recent_teammates(except: [], limit: RECENT_PICKS_LIMIT)
    my_games = games.select(:id)
    # Объединённых отсеиваем до limit, иначе они занимали бы места в выдаче.
    pickable = User.not_merged.where.not(id: [ id, *except ].compact).select(:id)
    last_seen = [ Participation, Prebooking ].map do |model|
      model.where(game_id: my_games, user_id: pickable).group(:user_id).maximum(:updated_at)
    end.reduce { |a, b| a.merge(b) { |_, x, y| [ x, y ].max } }

    ids = last_seen.sort_by { |_, at| at }.reverse.first(limit).map(&:first)
    User.where(id: ids).index_by(&:id).values_at(*ids)
  end

  # Тренеры моих последних игр с тренером, из тех, кого можно выбрать (among).
  def recent_coaches(among:)
    ids = games.where(with_coach: true).order(updated_at: :desc).limit(20).pluck(:coach_id, :second_coach_id).flatten.compact.uniq
    among.select { |coach| ids.include?(coach.id) }.sort_by { |coach| ids.index(coach.id) }.first(RECENT_PICKS_LIMIT)
  end

  # ensure registration token for bot-based registration
  def ensure_telegram_registration_token!
    return telegram_registration_token if telegram_registration_token.present?

    token = SecureRandom.hex(12)
    update_column(:telegram_registration_token, token)
    token
  end

  def clear_telegram_registration_token!
    update_column(:telegram_registration_token, nil)
  end

 def regenerate_telegram_registration_token!
   loop do
     token = SecureRandom.hex(12)
     # уникальность (индекс уникальный, но лучше не ловить исключение)
     unless self.class.exists?(telegram_registration_token: token)
       update_column(:telegram_registration_token, token)

       return token
     end
   end
 end

  def notify_via_telegram(text)
    return false unless telegram_chat_id.present?
    TelegramNotifier.send_message(telegram_chat_id, text)
  rescue => e
    Rails.logger.warn "Telegram send failed for User##{id}: #{e.message}"
    false
  end

  # Ник, каким человек подписан в телеграме. Валидация поля пропускает и @,
  # и пробелы по краям, поэтому канонический вид собираем здесь — как с
  # City.normalize_name, чтобы правило жило в одном месте.
  TELEGRAM_USERNAME_FORMAT = /\A[A-Za-z0-9_]{5,32}\z/

  def self.normalize_telegram_username(value)
    candidate = value.to_s.strip.delete_prefix("@")
    return nil unless candidate.match?(TELEGRAM_USERNAME_FORMAT)

    candidate
  end

  def telegram_handle
    nick = self.class.normalize_telegram_username(telegram_username)
    "@#{nick}" if nick
  end

  # Подпись автора в рассылках. E-mail сюда не попадает намеренно: письмо
  # уходит всей команде, и почта одного игрока не должна становиться известной
  # остальным. Если ни имени, ни ника нет — nil, и текст идёт без автора.
  def broadcast_label
    parts = [ name.presence, telegram_handle ].compact
    return nil if parts.empty?

    parts.length == 2 ? "#{parts.first} (#{parts.last})" : parts.first
  end

  private

  def ensure_player_statistic
    create_player_statistic unless player_statistic
  end

  # Новый город без новой связи отвязывает прежнюю: иначе city_id указывал бы
  # на город, которого в city_name уже нет. Связь остаётся, только если
  # city_name стал ровно названием связанного города.
  def forget_stale_city
    self.city = nil unless city && city.canonical_name == city_name
  end

  def normalize_email
    self.email = email.to_s.strip.downcase.presence
    true  # явно возвращаем true
  end

  def set_default_registration_source
    self.registration_source = "email" if registration_source.blank?
    true  # явно возвращаем true
  end

  def set_default_notification_channel
    self.notification_channel ||= telegram_chat_id.present? ? "telegram" : "email"
  end

  def skill_levels_values_valid
    return if skill_levels.blank?
    unless skill_levels.is_a?(Hash)
      errors.add(:skill_levels, "must be a hash")
      return
    end

    skill_levels.each do |sport, level|
      next if level.blank?
      unless SPORTS.include?(sport) && SKILL_LEVELS.include?(level)
        errors.add(:skill_levels, "contains invalid entry for #{sport}")
      end
    end
  end
end
