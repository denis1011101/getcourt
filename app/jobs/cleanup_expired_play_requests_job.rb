# Удаляет запросы «ищу партнёра, тренера или корт» через сутки после создания.
# Отклики уходят каскадом (dependent: :destroy), игры не трогаем.
class CleanupExpiredPlayRequestsJob < ApplicationJob
  queue_as :default

  def perform
    count = 0
    PlayRequest.expired.find_each do |play_request|
      play_request.destroy
      count += 1
    end
    Rails.logger.info "Destroyed #{count} expired PlayRequests" if count.positive?
  end
end
