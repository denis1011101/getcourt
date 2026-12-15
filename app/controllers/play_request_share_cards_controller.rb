# frozen_string_literal: true

class PlayRequestShareCardsController < ApplicationController
  skip_before_action :authenticate_user!, only: :show

  def show
    play_request = PlayRequest.includes(:city_record).find(params[:play_request_id])
    raise ActiveRecord::RecordNotFound if play_request.expired? || play_request.published_at.nil?

    data = PlayRequests::ShareCardRenderer.render_data(play_request, locale: I18n.locale)

    send_data data,
      filename: "getcourt-play-request-#{play_request.id}.png",
      type: "image/png",
      disposition: "inline"
  end
end
