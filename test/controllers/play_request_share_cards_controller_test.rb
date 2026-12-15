# frozen_string_literal: true

require "test_helper"

class PlayRequestShareCardsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = User.create!(email: "share-card-controller@example.com", name: "Owner")
  end

  test "returns inline PNG for a published play request without authentication" do
    play_request = PlayRequest.create!(
      user: @user,
      kind: "partner",
      city: "Yekaterinburg",
      sport: "Tennis",
      description: "Play tomorrow evening",
      source_url: "https://www.threads.com/@a/post/PUB1",
      published_at: Time.current
    )

    get play_request_share_card_path(play_request)
    assert_response :success
    assert_equal "image/png", response.media_type
    assert response.body.b.start_with?("\x89PNG\r\n\x1A\n".b)
  end

  test "returns 404 for unpublished or expired play requests" do
    unpublished = PlayRequest.create!(
      user: @user,
      kind: "partner",
      city: "Yekaterinburg",
      sport: "Tennis",
      description: "Draft only",
      source_url: "https://www.threads.com/@a/post/DRAFT1",
      published_at: nil
    )

    get play_request_share_card_path(unpublished)
    assert_response :not_found

    expired = PlayRequest.create!(
      user: @user,
      kind: "partner",
      city: "Yekaterinburg",
      sport: "Tennis",
      description: "Old request",
      source_url: "https://www.threads.com/@a/post/OLD1",
      published_at: 2.days.ago
    )

    get play_request_share_card_path(expired)
    assert_response :not_found
  end
end
