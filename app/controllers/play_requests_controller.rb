class PlayRequestsController < ApplicationController
  skip_before_action :authenticate_user!, only: :show
  before_action :set_play_request, only: %i[show respond close]

  def show
    prepare_responses
  end

  def create
    @play_request = PlayRequest.new(play_request_params.merge(user: current_user))
    for_game = params[:intent] == "game"

    if for_game && !@play_request.convertible?
      @play_request.errors.add(:base, t("play_requests.game_for_partners"))
      return render :draft, status: :unprocessable_entity
    end

    @play_request.published_at = Time.current unless for_game
    return render :draft, status: :unprocessable_entity unless @play_request.save

    redirect_to_request_or_game(for_game)
  rescue ActiveRecord::RecordNotUnique
    @play_request = PlayRequest.find_by!(user: current_user, source_url: @play_request.source_url)
    unless for_game
      @play_request.with_lock do
        if @play_request.published_at.nil? && @play_request.closed_at.nil?
          @play_request.update!(play_request_params.merge(published_at: Time.current))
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

  private

  def set_play_request
    @play_request = PlayRequest.find(params[:id])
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
