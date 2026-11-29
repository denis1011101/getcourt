class GamesController < ApplicationController
  include LocationFilters

  before_action :handle_mark_not_happened, only: [ :show ]
  before_action :set_game, only: %i[show edit update destroy toggle_urgent_player_search accept_coach_invitation decline_coach_invitation]
  before_action :authorize_manage_game!, only: %i[edit update destroy toggle_urgent_player_search]
  before_action :prepare_coaches, only: %i[new create edit update]
  before_action :prepare_training_blocks, only: %i[new create edit update]
  before_action :set_play_request_for_game, only: %i[new create], if: -> { params[:play_request_id].present? }
  skip_before_action :authenticate_user!, only: %i[index show]

  helper_method :display_date, :display_time, :game_badges

  def index
    @featured_match = FeaturedMatch.banner.first
    @sports = SportCatalog::SPORTS
    @skill_levels = Game.where.not(skill_level: [ nil, "" ]).distinct.order(:skill_level).pluck(:skill_level)

    load_browse_locations
    normalize_location_params!

    canonical_path = canonical_games_path
    if request.get? && canonical_path.present? && request.fullpath != canonical_path
      redirect_to canonical_path, status: :moved_permanently and return
    end

    active_locations = Game.joins(:court).distinct.pluck("courts.city_name", "courts.country_code") + @request_locations
    active_locations << [ params[:city], params[:country] ] if params[:city].present? || params[:country].present?
    prepare_location_filters(active_locations.map(&:first), cities_by_country: group_locations(active_locations))
    @canonical_games_url = "https://#{ApplicationHelper.canonical_host_for(request)}#{canonical_path || request.path}"
    @games_meta_title = games_meta_title
    @games_meta_description = games_meta_description

    prepare_play_requests

    search = Games::Search.new
      .sport(params[:sport])
      .skill_level(params[:skill_level])
      .urgent_only(params[:looking_for_players])
      .tournament_only(params[:tournament_games])

    search.in_cities(params[:city]) if params[:city].present?
    scoped_games = filter_game_country(search.ordered)

    if params[:my_games].present? && current_user
      scoped_games = scoped_games.where(
        "games.user_id = :uid OR games.id IN (SELECT game_id FROM participations WHERE user_id = :uid)",
        uid: current_user.id
      )
    end

    if params[:with_spots].present? || current_user&.city_name.present?
      games = scoped_games.to_a
      games = Games::Search.with_spots(games) if params[:with_spots].present?
      games = sort_games_for_user(games)
      @pagy, @games = pagy_array(games)
    else
      @pagy, @games = pagy(scoped_games)
    end
  end

  def show
    prepare_training_plan_proposals
    prepare_prebooking_slots
    @play_request = PlayRequest.find_by(game: @game)
  end

  def new
    @game = Game.new(@play_request ? @play_request.game_attributes : {})
  end

  def create
    gp = sanitized_game_params
    @game = Game.new(gp.merge(user: current_user))
    @new_training_blocks = build_inline_training_blocks

    if inline_training_blocks_valid? && save_new_game
      save_inline_training_blocks
      @game.ensure_prebookings_for_next_weeks if @game.prebooking_enabled?
      apply_training_plan
      coaches_awaiting_invitation.each { |coach| deliver_coach_invitation(coach) }
      redirect_to @game, notice: "Game was successfully created."
    else
      return redirect_to @play_request.game, status: :see_other if @play_request&.game

      @game.validate if @game.errors.empty?
      Rails.logger.warn "Game save failed: #{ @game.errors.full_messages.join('; ') }"
      render :new, status: :unprocessable_entity
    end
  end

  def edit
  end

  def update
    @game.assign_attributes(sanitized_game_params)
    @new_training_blocks = build_inline_training_blocks

    if inline_training_blocks_valid? && @game.save
      save_inline_training_blocks
      @game.ensure_prebookings_for_next_weeks if @game.prebooking_enabled?
      apply_training_plan
      coaches_awaiting_invitation.each { |coach| deliver_coach_invitation(coach) }
      # The web form saves every field at once, so one message covers the whole edit.
      GameChangeNotifier.notify(game: @game, actor: current_user, changes: @game.saved_changes)
      redirect_to @game, notice: "Game was successfully updated."
    else
      @game.validate
      Rails.logger.warn "Game update failed: #{ @game.errors.full_messages.join('; ') }"
      render :edit, status: :unprocessable_entity
    end
  end

  def destroy
    @game.destroy
    redirect_to games_url, notice: "Game was successfully destroyed."
  end

  def accept_coach_invitation
    return head :forbidden unless @game.answer_coach_invitation!(current_user, "accepted")

    redirect_to @game, notice: t("games.show.coach_invitation_accepted")
  end

  def decline_coach_invitation
    return head :forbidden unless @game.answer_coach_invitation!(current_user, "declined")

    redirect_to @game, notice: t("games.show.coach_invitation_declined")
  end

  def toggle_urgent_player_search
    was_enabled = @game.urgent_player_search?
    # Без корта поиск не объявить (см. Game#court_chosen_for_player_search) —
    # причину показываем словами, а не падаем 500.
    unless @game.update(urgent_player_search: !was_enabled)
      return redirect_to @game, alert: @game.errors.full_messages.to_sentence
    end

    state = @game.urgent_player_search? ? "enabled" : "disabled"
    redirect_to @game, notice: "Players search #{state}."
  end

  # Слоты под занятия показанного месяца: на создании игры их заводят только на
  # ближайшие даты, а в месяце занятий может быть больше.
  def prepare_prebooking_slots
    return unless user_signed_in? && @game.prebooking_enabled?

    month = @game.prebooking_month(params[:month])
    @game.ensure_prebookings_for_dates(@game.prebooking_dates_in(month)) if month
  end

  # GET /games/training_plan_fragment
  # Библиотека зависит от выбранных тренеров, а выбирают их прямо в форме,
  # поэтому список блоков перезагружаем без перезагрузки страницы.
  def training_plan_fragment
    owner_ids = ([ current_user.id ] + Array(params[:coach_ids]).map(&:to_i)).reject(&:zero?).uniq
    # Блоки собранного плана остаются в списке и после смены тренера, но берём
    # мы их из самой игры: присланным id верить нельзя.
    game = Game.find_by(id: params[:game_id])
    planned_ids = game && can_manage?(game) ? game.training_block_ids : []

    render partial: "games/training_plan_library", locals: {
      blocks: TrainingBlock.available_for(owner_ids, planned_ids).ordered,
      selected_ids: Array(params[:training_block_ids]).map(&:to_i)
    }
  end

  # GET /games/prebooking_fragment
  def prebooking_fragment
    if params[:game_id].present?
      @game = Game.find_by(id: params[:game_id]) || Game.new
      @game.recurring = ActiveModel::Type::Boolean.new.cast(params[:recurring])
    else
      @game = Game.new(recurring: ActiveModel::Type::Boolean.new.cast(params[:recurring]))
    end

    render partial: "games/prebooking_fragment", locals: { game: @game }
  end

  # TODO: implement marking an occurrence as "not happened".
  # For now we only log and do nothing — the button will open the game page.
  def handle_mark_not_happened
    return unless params[:mark_not_happened].present?
    Rails.logger.info("[TODO] mark_not_happened clicked for game=#{params[:id]} (not implemented)")
  end

  private

  def load_browse_locations
    @court_locations = Court.distinct.pluck(:city_name, :country_code)
    @request_locations = PlayRequest.open.left_joins(:city_record).distinct.pluck(:city, "cities.country_code")
    locations = @court_locations + @request_locations
    @legacy_city_countries = city_country_map_for(locations.filter_map { |city, country| city if country.blank? })
    @request_locations.each do |city, country|
      next if country.present? || @legacy_city_countries.key?(city)

      @legacy_city_countries[city] = PlayRequest.location_override_for(city)&.last
    end
    @browse_cities_by_country = group_locations(locations)
  end

  def group_locations(locations)
    locations.filter_map do |city, country|
      code = country.presence || @legacy_city_countries[city]
      [ city, code ] if code.present?
    end.group_by(&:last).transform_values { |pairs| pairs.filter_map { |city, _| city.presence }.uniq }
  end

  def filter_game_country(games)
    country = params[:country].presence
    return games unless country

    legacy_cities = @court_locations.filter_map { |city, code| city if code.blank? && @legacy_city_countries[city] == country }
    courts = Court.where(country_code: country).or(Court.where(country_code: [ nil, "" ], city_name: legacy_cities))
    games.where(court_id: courts.select(:id))
  end

  def prepare_play_requests
    requests = PlayRequest.open.order(published_at: :desc, id: :desc)
    if params[:city].present?
      city_key = normalized_city(params[:city])
      names = @request_locations.filter_map { |city, _| city if normalized_city(city) == city_key }.uniq
      requests = requests.where(city: names)
    end
    if (country = params[:country].presence)
      legacy_cities = @request_locations.filter_map { |city, code| city if code.blank? && @legacy_city_countries[city] == country }
      requests = requests.where(city_id: City.where(country_code: country))
        .or(requests.where(city_id: nil, city: legacy_cities))
    end
    requests = requests.where(sport: params[:sport]) if params[:sport].present?
    requests = requests.where(skill_level: params[:skill_level]) if params[:skill_level].present?
    requests = requests.where(user: current_user) if params[:my_games].present? && current_user
    @play_requests_pagy, @play_requests = pagy(requests, page_key: "requests_page", limit: 6)
  end

  def set_play_request_for_game
    @play_request = PlayRequest.find(params[:play_request_id])
    raise ActiveRecord::RecordNotFound unless can_manage?(@play_request)
    return redirect_to @play_request.game, status: :see_other if @play_request.game

    raise ActiveRecord::RecordNotFound unless @play_request.convertible?
  end

  def save_new_game
    return @game.save unless @play_request

    @play_request.with_lock do
      unless @play_request.convertible?
        @game.errors.add(:base, t("play_requests.closed"))
        return false
      end

      @game.validate
      @game.errors.add(:time, :blank) if @game.time.blank?
      @game.errors.add(:court, :blank) if @game.court.nil?
      return false if @game.errors.any? || !@game.save

      @play_request.update!(game: @game, closed_at: Time.current)
    end
  end

  def prepare_coaches
    @coaches = User.not_merged.where(coach: true).order(:name)
  end

  # Правки плана видны всем, кто открыл тренировку, а предлагать их может тот,
  # кто выйдет на корт: состав, тренеры и организатор.
  def prepare_training_plan_proposals
    @training_plan_proposals = TrainingPlanProposal.none
    @proposal_training_blocks = TrainingBlock.none
    @can_propose_training_plan = false
    return unless @game.training?

    @training_plan_proposals = @game.training_plan_proposals.open.includes(:user).recent_first
    return unless current_user && (current_user.admin? || @game.team_member_ids.include?(current_user.id))

    @can_propose_training_plan = true
    # Блок из личной библиотеки автора правки виден остальным в её списке —
    # иначе организатор потерял бы его, сохраняя ту же правку.
    @proposal_training_blocks = TrainingBlock.available_for(
      ([ current_user.id, @game.user_id ] + @game.assigned_coach_ids).compact.uniq,
      @game.training_block_ids + @training_plan_proposals.flat_map(&:training_block_ids)
    ).ordered
  end

  # В форме показываем свою библиотеку, библиотеки тренеров этой тренировки и
  # общие блоки GetCourt: остальные чужие блоки организатору ни к чему.
  def prepare_training_blocks
    @training_blocks = TrainingBlock.available_for(training_library_owner_ids, planned_training_block_ids).ordered
  end

  # На создании игры плана ещё нет, а у сохранённой игры блоки плана должны
  # оставаться в списке, даже если тренер убрал их из общих.
  def planned_training_block_ids
    @game&.persisted? ? @game.training_block_ids : []
  end

  # Тренеров берём и из формы: на создании игры @game ещё нет, а библиотека
  # выбранного тренера нужна уже там.
  def training_library_owner_ids
    submitted = [ params.dig(:game, :coach_id), params.dig(:game, :second_coach_id) ]

    ([ current_user&.id ] + Array(@game&.assigned_coach_ids) + submitted).map(&:to_i).reject(&:zero?).uniq
  end

  def apply_training_plan
    # План приходит только из формы игры, поэтому пустой запрос его не стирает.
    return unless params[:game].respond_to?(:key?) && params[:game].key?(:training_block_ids)
    return unless @game.training?

    ids = training_plan_params[:ids] + @new_training_blocks.map(&:id)
    # Блок из чужой библиотеки в план не попадает, даже если его id прислали в форме.
    allowed_ids = TrainingBlock.available_for(training_plan_owner_ids, @game.training_block_ids).where(id: ids).pluck(:id)

    @game.replace_training_plan!(ids.uniq.select { |id| allowed_ids.include?(id) })
  end

  def training_plan_params
    raw = params.fetch(:game, ActionController::Parameters.new)
    submitted = raw[:new_training_blocks]
    submitted = submitted.values if submitted.respond_to?(:values)

    @training_plan_params ||= {
      ids: Array(raw[:training_block_ids]).map(&:to_i),
      new_blocks: Array(submitted).filter_map { |block| block.permit(:title, :description, :duration_minutes, :video_url, :shared) if block.respond_to?(:permit) }
    }
  end

  # Блоки собираем до сохранения игры: иначе игра сохранится, а блок с опечаткой
  # молча потеряется вместе со своим местом в плане.
  def build_inline_training_blocks
    return [] unless @game.training? || @game.with_coach?

    training_plan_params[:new_blocks]
      .reject { |attrs| attrs.values.all?(&:blank?) }
      .uniq { |attrs| attrs[:title].to_s.strip.downcase }
      .map { |attrs| TrainingBlock.build_for(current_user, attrs) }
  end

  def inline_training_blocks_valid?
    @new_training_blocks.map(&:valid?).all?
  end

  def save_inline_training_blocks
    @new_training_blocks.each(&:save!)
  end

  def training_plan_owner_ids
    ([ current_user.id ] + @game.assigned_coach_ids).uniq
  end

  # Приглашение уходит на смену слота, а не набора тренеров: если тренеров
  # поменять местами, модель сбросит оба статуса в pending, и по одному только
  # набору id никто бы приглашения не получил.
  def coaches_awaiting_invitation
    %i[coach second_coach].filter_map do |slot|
      @game.public_send(slot) if @game.saved_change_to_attribute?("#{slot}_id")
    end
  end

  def deliver_coach_invitation(coach)
    GameInvitationDelivery.new(
      game: @game,
      inviter: current_user,
      game_url: game_url(@game)
    ).deliver(user: coach, role: :coach)
  rescue => error
    Rails.logger.error("[GamesController] coach invitation failed: #{error.class}: #{error.message}")
  end

  def authorize_manage_game!
    unless can_manage?(@game)
      head :forbidden
    end
  end

  def set_game
    @game = Game.find(params[:id])
  end

  def sort_games_for_user(games)
    return games.sort_by { |game| time_sort_key(game) } unless current_user&.city_name.present?

    user_city = normalized_city(current_user.city_name)
    return games.sort_by { |game| time_sort_key(game) } unless user_city

    local, other = games.partition { |game| normalized_city(game.court&.city_name) == user_city }
    local_upcoming, local_past = local.partition { |game| upcoming_game?(game) }
    other_upcoming, other_past = other.partition { |game| upcoming_game?(game) }

    sorted_local_upcoming = local_upcoming.sort_by { |game| local_upcoming_sort_key(game, user_city) }
    sorted_local_past = local_past.sort_by { |game| time_sort_key(game) }
    sorted_other_upcoming = other_upcoming.sort_by { |game| time_sort_key(game) }
    sorted_other_past = other_past.sort_by { |game| time_sort_key(game) }

    sorted_local_upcoming + sorted_local_past + sorted_other_upcoming + sorted_other_past
  end

  def upcoming_game?(game)
    date = game_sorting_date(game)
    date.nil? || date >= Date.current
  end

  def time_sort_key(game)
    date = game_sorting_date(game)

    if upcoming_game?(game)
      [ 0, date || Date.new(9999, 12, 31), game.time.to_s ]
    else
      [ 1, -date.to_time.to_i, game.time.to_s ]
    end
  end

  def game_sorting_date(game)
    # Order by the same occurrence the card shows, not by the original start date.
    game.display_date_for_show || game.date
  end

  def local_upcoming_sort_key(game, city_name)
    [
      game_sorting_date(game) || Date.new(9999, 12, 31),
      proximity_sort_key(game, city_name),
      game.time.to_s
    ]
  end

  def proximity_sort_key(game, city_name)
    city = user_city_record(city_name)
    return Float::INFINITY unless city&.latitude && city&.longitude

    coords = game.court&.coordinates.to_s.split(",")
    return Float::INFINITY unless coords.length == 2

    haversine_distance(city.latitude.to_f, city.longitude.to_f, coords[0].to_f, coords[1].to_f)
  end

  def user_city_record(city_name)
    aliases = city_aliases_for(city_name)
    @user_city_record ||= City.where("lower(name) IN (?)", aliases).order(population: :desc).first
  end

  def haversine_distance(lat1, lon1, lat2, lon2)
    rad = Math::PI / 180
    dlat = (lat2 - lat1) * rad
    dlon = (lon2 - lon1) * rad
    a = Math.sin(dlat / 2)**2 + Math.cos(lat1 * rad) * Math.cos(lat2 * rad) * Math.sin(dlon / 2)**2
    6_371 * 2 * Math.asin(Math.sqrt(a))
  end

  def game_params
    params.require(:game).permit(:court_id, :kind, :recurring, :recurring_monthly, :occurrences_per_week, :with_coach, :coach_id, :second_coach_id, :guest_coach_name, :date, :dates, :time, :players_count, :skill_level, :sport, :surface, :environment, :prebooking_enabled, :reset_lineup, :release_court_on_reset, :urgent_player_search, :duration_minutes, :comment)
  end

  def display_date(game)
    nd = game.display_date_for_show || game.date
    nd ? nd.strftime("%Y-%m-%d") : (game.date.presence || "—")
  end

  def display_time(game)
    nt = game.next_time
    if nt.is_a?(String)
      nt.presence || "—"
    elsif nt.respond_to?(:strftime)
      nt.strftime("%H:%M")
    else
      "—"
    end
  end

  def game_badges(game)
    badges = []

    if game.respond_to?(:training?) && game.training?
      badges << { text: I18n.t("games.badges.training"),
                  classes: "inline-flex items-center rounded-full bg-violet-50 px-2 py-0.5 text-xs font-medium text-violet-700 mr-2" }
    end

    # sport badge (if game.sport present)
    if game.respond_to?(:sport) && game.sport.present?
      badges << { text: game.sport.to_s.titleize,
                  classes: "inline-flex items-center rounded-full bg-gray-100 px-2 py-0.5 text-xs font-medium text-gray-800 mr-2" }
    end

    # surface (hard / clay / grass / artificial grass)
    if game.respond_to?(:surface_label) && game.surface_label.present?
      badges << { text: game.surface_label,
                  classes: "inline-flex items-center rounded-full bg-amber-50 px-2 py-0.5 text-xs font-medium text-amber-700 mr-2" }
    end

    # environment (indoor / outdoor)
    if game.respond_to?(:environment_label) && game.environment_label.present?
      badges << { text: game.environment_label,
                  classes: "inline-flex items-center rounded-full bg-sky-50 px-2 py-0.5 text-xs font-medium text-sky-700 mr-2" }
    end

    # required skill level (support several possible attribute names)
    skill_attr = %w[min_skill skill_level level].find { |a| game.respond_to?(a) && game.public_send(a).present? }
    if skill_attr
      lvl = game.public_send(skill_attr).to_s
      if User::SKILL_LEVELS.include?(lvl)
        badges << { text: lvl.titleize,
                    classes: "inline-flex items-center rounded-full bg-yellow-50 px-2 py-0.5 text-xs font-medium text-yellow-700 mr-2" }
      end
    end

    # with_coach / need coach
    if game.respond_to?(:with_coach) && game.with_coach?
      badges << { text: I18n.t("games.badges.with_coach"),
                  classes: "inline-flex items-center rounded-full bg-blue-50 px-2 py-0.5 text-xs font-medium text-blue-700 mr-2" }
    elsif game.respond_to?(:needs_coach) && game.needs_coach?
      badges << { text: I18n.t("games.badges.need_coach"),
                  classes: "inline-flex items-center rounded-full bg-blue-50/20 px-2 py-0.5 text-xs font-medium text-blue-700 mr-2" }
    end

    if game.respond_to?(:participations) && !game.players_count_chosen?
      badges << {
        text: I18n.t("games.badges.players_count_pending", taken: game.spots_taken),
        classes: "inline-flex items-center rounded-full bg-gray-100 px-2 py-0.5 text-xs font-medium text-gray-700 mr-2"
      }
    elsif game.respond_to?(:participations)
      required = game.required_players
      taken = game.spots_taken
      spots_left = game.spots_left
      badges << {
        text: I18n.t("games.badges.spots_left", count: spots_left, taken: taken, required: required),
        classes: "inline-flex items-center rounded-full bg-red-50 px-2 py-0.5 text-xs font-medium text-red-700 mr-2"
      }
    end

    # recurring / weekly
    if game.respond_to?(:recurring) && game.recurring?
      badges << { text: I18n.t("games.badges.weekly"),
                  classes: "inline-flex items-center rounded-full bg-green-50 px-2 py-0.5 text-xs font-medium text-green-700 mr-2" }
    end

    badges
  end

  def sanitized_game_params
    gp = apply_selected_dates(game_params.to_h)
    gp["date"] = gp["date"].presence
    gp["time"] = gp["time"].presence
    gp["recurring"] = ActiveModel::Type::Boolean.new.cast(gp["recurring"]) if gp.key?("recurring")
    gp["recurring_monthly"] = ActiveModel::Type::Boolean.new.cast(gp["recurring_monthly"]) if gp.key?("recurring_monthly")
    gp["kind"] = gp["kind"].presence || "game" if gp.key?("kind")
    gp["with_coach"] = ActiveModel::Type::Boolean.new.cast(gp["with_coach"]) if gp.key?("with_coach")
    gp["urgent_player_search"] = ActiveModel::Type::Boolean.new.cast(gp["urgent_player_search"]) if gp.key?("urgent_player_search")
    gp["occurrences_per_week"] = gp["occurrences_per_week"].to_i if gp.key?("occurrences_per_week")
    gp["players_count"] = gp["players_count"].presence&.to_i if gp.key?("players_count")
    gp["sport"] = gp["sport"].presence if gp.key?("sport")
    gp["skill_level"] = gp["skill_level"].presence if gp.key?("skill_level")
    gp["surface"] = gp["surface"].presence if gp.key?("surface")
    gp["environment"] = gp["environment"].presence if gp.key?("environment")
    gp
  end

  # Календарь в форме отдаёт список отмеченных дат — он и есть расписание. Игра
  # остаётся одной записью, у которой переезжает дата, а не рассыпается на
  # копии: самая ранняя отметка становится её датой, все отметки — занятиями, а
  # их дни недели — правилом еженедельного повтора, если он включён.
  def apply_selected_dates(gp)
    dates = Array(gp.delete("dates").to_s.split(",")).filter_map { |value| Date.parse(value) rescue nil }.uniq.sort
    return gp if dates.empty?

    gp["date"] = dates.first
    gp["occurrence_dates"] = dates.map(&:to_s)
    gp["recurrence_days"] = dates.map(&:wday)
    gp
  end

  # Слаг, которого нет среди наших городов и стран, — это 404, а не редирект на
  # родителя: раньше «/games/georgia/tbilisi» без известного нам города уводил
  # 301-м на главную, «/courts/turkey/istanbul» — на страницу страны, и Google
  # копил такие адреса как «Page with redirect». Известный город без игр при
  # этом остаётся обычной страницей.
  def normalize_location_params!
    if params[:country_slug].present?
      params[:country] = country_code_for_slug(params[:country_slug])
      raise ActionController::RoutingError, "Unknown country slug: #{params[:country_slug]}" if params[:country].blank?
    end

    if params[:city_slug].present?
      params[:city] = city_name_for_slug(params[:city_slug], params[:country])
      raise ActionController::RoutingError, "Unknown city slug: #{params[:city_slug]}" if params[:city].blank?
    end

    return if params[:country].present? || params[:city].blank?

    matches = @browse_cities_by_country.select { |_, names| names.include?(params[:city]) }.keys
    params[:country] = matches.first if matches.one?
  end

  def country_code_for_slug(country_slug)
    slug = country_slug.to_s
    # The country code itself keeps working as a slug: links minted before the
    # country had a name in COUNTRY_NAMES still resolve.
    @browse_cities_by_country.keys.find do |country_code|
      country_name_for(country_code).parameterize == slug || country_code.to_s.downcase == slug
    end
  end

  def city_name_for_slug(city_slug, country_code)
    @browse_cities_by_country.fetch(country_code, []).find { |name| city_slug_for(name) == city_slug.to_s }
  end

  def city_slug_for(city_name)
    city_name.to_s.parameterize.presence || City.fold_name(city_name).parameterize
  end

  def canonical_games_path
    query = request.query_parameters.except("commit", "country", "city", "country_slug", "city_slug")
    fallback_query = request.query_parameters.except("commit", "country_slug", "city_slug")
    country_slug = country_name_for(params[:country]).parameterize.presence
    city_slug = city_slug_for(params[:city]).presence
    query["city"] = params[:city] if country_slug && city_slug.nil? && params[:city].present?

    base_path =
      if country_slug.present?
        games_browse_path(country_slug: country_slug, city_slug: city_slug.presence)
      elsif params[:country].present? || params[:city].present?
        request.path
      else
        root_path
      end

    if country_slug.blank? && (params[:country].present? || params[:city].present?)
      return base_path if fallback_query.empty?

      uri = URI(base_path)
      uri.query = fallback_query.to_query
      return uri.to_s
    end

    return base_path if query.empty?

    uri = URI(base_path)
    uri.query = query.to_query
    uri.to_s
  end

  def games_meta_title
    location = games_meta_location
    sport = params[:sport].to_s.titleize.presence

    if location.present? && sport.present?
      I18n.t("games.meta.title.location_sport", sport: sport, location: location)
    elsif location.present?
      I18n.t("games.meta.title.location", location: location)
    elsif sport.present?
      I18n.t("games.meta.title.sport", sport: sport)
    else
      I18n.t("games.meta.title.default")
    end
  end

  def games_meta_description
    location = games_meta_location
    sport = params[:sport].to_s.downcase.presence

    if location.present? && sport.present?
      I18n.t("games.meta.description.location_sport", sport: sport, location: location)
    elsif location.present?
      I18n.t("games.meta.description.location", location: location)
    elsif sport.present?
      I18n.t("games.meta.description.sport", sport: sport)
    else
      I18n.t("games.meta.description.default")
    end
  end

  def games_meta_location
    [ params[:city].presence, (country_name_for(params[:country]) if params[:country].present?) ].compact.uniq.join(", ").presence
  end
end
