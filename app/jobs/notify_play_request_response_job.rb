# Сообщает автору запроса о новом отклике тем каналом, который он выбрал
# (telegram или email) — через общий NotificationDelivery.
class NotifyPlayRequestResponseJob < ApplicationJob
  queue_as :default

  def perform(response_id)
    response = PlayRequestResponse.find_by(id: response_id)
    return unless response

    play_request = response.play_request
    url = "#{ENV.fetch("APP_HOST", ENV.fetch("HOSTNAME", "https://getcourt.co"))}/play_requests/#{play_request.id}"
    notification = NotificationDelivery::Notification.new(
      subject: ->(locale) { Telegram::I18n.t(:play_request_response_subject, locale: locale) },
      body: lambda do |locale, channel|
        name = Telegram::Helpers::UserLookup.display_name(
          response.user, fallback: Telegram::I18n.t(:user_fallback, locale: locale), channel: channel
        )
        "#{Telegram::I18n.t(:play_request_response, locale: locale, name: name, message: response.message)}\n#{url}"
      end,
      actions: ->(locale) { [ { label: Telegram::I18n.t(:play_request_open, locale: locale), url: url } ] }
    )

    NotificationDelivery.deliver(user: play_request.user, notification: notification)
  end
end
