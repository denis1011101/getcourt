class PlayRequestsController < ApplicationController
  skip_before_action :authenticate_user!, only: :show
  before_action :set_play_request, only: %i[show respond close approve_city]

  def show
    prepare_responses
  end

  def create
    @play_request = PlayRequest.new(resolved_play_request_params.merge(user: current_user))
    for_game = params[:intent] == "game"

    if for_game && !@play_request.convertible?
      @play_request.errors.add(:base, t("play_requests.game_for_partners"))
      return render :draft, status: :unprocessable_entity
    end

    @play_request.published_at = Time.current unless for_game
    PlayRequest.expired.where(user: current_user, source_url: @play_request.source_url).delete_all
    return render :draft, status: :unprocessable_entity unless @play_request.save

    notify_new_city_if_needed(@play_request)
    redirect_to_request_or_game(for_game)
  rescue ActiveRecord::RecordNotUnique
    @play_request = PlayRequest.find_by!(user: current_user, source_url: @play_request.source_url)
    unless for_game
      @play_request.with_lock do
        if @play_request.published_at.nil? && @play_request.closed_at.nil?
          @play_request.update!(resolved_play_request_params.merge(published_at: Time.current))
          notify_new_city_if_needed(@play_request)
        end
      end
    end
    redirect_to_request_or_game(for_game)
  end

  def respond
    return head :forbidden if @play_request.user_id == current_user.id

    @play_request.with_lock do
      return head :unprocessable_entity unless @play_request.open?

      @response = @play_request.responses.find_or_create_by(user: current_user) do |reply|
        reply.message = params.expect(play_request_response: [ :message ])[:message]
      end
    end

    if @response.persisted?
      NotifyPlayRequestResponseJob.perform_later(@response.id) if @response.previously_new_record?
      redirect_to @play_request, status: :see_other
    else
      prepare_responses
      render :show, status: :unprocessable_entity
    end
  end

  def close
    return head :forbidden unless can_manage?(@play_request)

    @play_request.with_lock do
      @play_request.update!(closed_at: Time.current) if @play_request.open?
    end
    redirect_to @play_request, status: :see_other
  end

  def approve_city
    return head :forbidden unless current_user&.admin?

    @city_approval = params.permit(:country_code, :region, :latitude, :longitude)
    country_code = @city_approval[:country_code].to_s.strip.upcase
    return city_approval_error(:invalid_country) unless LocationFilters::COUNTRY_NAMES.key?(country_code)

    coordinates = city_coordinates
    return city_approval_error(:invalid_coordinates) unless coordinates

    region = @city_approval[:region].to_s.strip.presence
    return city_approval_error(:invalid_region) if region && region.length > 100

    @play_request.with_lock do
      unless @play_request.known_city?
        city = City.find_or_create_by!(name: @play_request.city, country_code: country_code) do |entry|
          entry.assign_attributes(coordinates.merge(asciiname: City.fold_name(@play_request.city), population: 0, region: region))
        end
        @play_request.update!(city_record: city)
      end
    end

    redirect_to @play_request, notice: t("play_requests.city_approved"), status: :see_other
  end

  private

  def city_coordinates
    latitude = @city_approval[:latitude].to_s.strip
    longitude = @city_approval[:longitude].to_s.strip
    return {} if latitude.empty? && longitude.empty?

    lat = BigDecimal(latitude, exception: false)
    lng = BigDecimal(longitude, exception: false)
    return unless lat&.between?(-90, 90) && lng&.between?(-180, 180)

    { latitude: lat, longitude: lng }
  end

  def city_approval_error(key)
    flash.now[:alert] = t("play_requests.#{key}")
    prepare_responses
    render :show, status: :unprocessable_entity
  end

  def resolved_play_request_params
    city = City.find_by(id: params[:selected_city_id]) if params[:selected_city_id].present?
    attrs = play_request_params.merge(city_record: city)
    city ? attrs.merge(city: city.canonical_name) : attrs
  end

  def notify_new_city_if_needed(play_request)
    return unless play_request.published_at.present?
    return if play_request.known_city?

    Telegram::AdminNotifier.notify_new_city(play_request, base_url: request.base_url)
  end

  def set_play_request
    @play_request = PlayRequest.find(params[:id])
    raise ActiveRecord::RecordNotFound if @play_request.expired?
    return if @play_request.published_at.present? || can_manage?(@play_request)

    raise ActiveRecord::RecordNotFound
  end

  def prepare_responses
    if can_manage?(@play_request)
      @responses = @play_request.responses.includes(:user).order(:created_at)
    elsif current_user
      @response ||= @play_request.responses.find_by(user: current_user)
    end
  end

  def redirect_to_request_or_game(for_game)
    destination = if @play_request.game
      @play_request.game
    elsif for_game && @play_request.convertible?
      new_game_path(play_request_id: @play_request.id)
    else
      @play_request
    end
    redirect_to destination, status: :see_other
  end

  def play_request_params
    params.expect(play_request: %i[kind city sport skill_level description source_url proposed_date proposed_time court_name])
  end
end
