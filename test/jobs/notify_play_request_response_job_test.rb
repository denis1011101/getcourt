require "test_helper"

class NotifyPlayRequestResponseJobTest < ActiveJob::TestCase
  include ActionMailer::TestHelper

  setup do
    @author = User.create!(email: "pr-author@example.com", name: "Author", locale: "en")
    @player = User.create!(email: "pr-player@example.com", name: "Player")
    request = PlayRequest.create!(
      user: @author, kind: "partner", sport: "Tennis", city: "Moscow", description: "Play?",
      source_url: "https://www.threads.com/@a/post/n1", published_at: Time.current
    )
    @response = request.responses.create!(user: @player, message: "I'm in")
  end

  test "emails the author when email is the chosen channel" do
    @author.update_columns(notification_channel: "email")
    assert_enqueued_emails(1) { NotifyPlayRequestResponseJob.perform_now(@response.id) }
  end

  test "sends a telegram message with a link when telegram is the chosen channel" do
    @author.update_columns(telegram_chat_id: 12_345, telegram_locale: "en", notification_channel: "telegram")
    sent = nil
    stub_singleton(Telegram::Api, :send_with_buttons, ->(*args, **) { sent = args }) do
      NotifyPlayRequestResponseJob.perform_now(@response.id)
    end
    assert_equal 12_345, sent.first
    assert_includes sent.second, "I'm in"
    assert_includes sent.third.first.first[:url], "/play_requests/#{@response.play_request_id}"
  end
end
