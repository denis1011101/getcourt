# frozen_string_literal: true

require "test_helper"

class PlayRequests::ShareCardRendererTest < ActiveSupport::TestCase
  setup do
    @user = User.create!(email: "card-owner@example.com", name: "Owner")
  end

  test "omits skill level badge when skill_level is blank and includes it when set" do
    without_level = PlayRequest.create!(
      user: @user,
      kind: "partner",
      city: "Yekaterinburg",
      sport: "Tennis",
      skill_level: nil,
      description: "Looking for a hitting partner",
      source_url: "https://www.threads.com/@a/post/NOLEVEL",
      published_at: Time.current
    )

    svg_without = PlayRequests::ShareCardRenderer.svg_markup(without_level, locale: :en)
    assert_includes svg_without, "Yekaterinburg"
    assert_includes svg_without, "Looking for a partner"
    assert_not_includes svg_without, "Intermediate"
    assert_not_includes svg_without, "Advanced"

    with_level = PlayRequest.create!(
      user: @user,
      kind: "slot",
      city: "Yekaterinburg",
      sport: "Tennis",
      skill_level: "advanced",
      court_name: "Central Club",
      description: "Free indoor court at 19:00",
      source_url: "https://www.threads.com/@a/post/WITHLEVEL",
      published_at: Time.current
    )

    svg_with = PlayRequests::ShareCardRenderer.svg_markup(with_level, locale: :en)
    assert_includes svg_with, "Offering a court slot"
    assert_includes svg_with, "Advanced"
    assert_includes svg_with, "Central Club"
  end

  test "renders a valid PNG image" do
    play_request = PlayRequest.create!(
      user: @user,
      kind: "coach",
      city: "Yekaterinburg",
      sport: "Tennis",
      description: "Looking for a coach on weekends",
      source_url: "https://www.threads.com/@a/post/PNGCHECK",
      published_at: Time.current
    )

    png = PlayRequests::ShareCardRenderer.render_data(play_request, locale: :en)
    assert png.start_with?("\x89PNG\r\n\x1A\n".b)
  end
end
