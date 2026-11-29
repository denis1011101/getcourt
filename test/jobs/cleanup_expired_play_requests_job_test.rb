require "test_helper"

class CleanupExpiredPlayRequestsJobTest < ActiveJob::TestCase
  test "removes requests older than a day and keeps fresh ones" do
    user = users(:one)
    attrs = { user: user, kind: "partner", sport: "Tennis", city: "Moscow", description: "Play?" }
    old = PlayRequest.create!(attrs.merge(source_url: "https://www.threads.com/@a/post/old1", published_at: 2.days.ago))
    old.update_columns(created_at: 25.hours.ago)
    fresh = PlayRequest.create!(attrs.merge(source_url: "https://www.threads.com/@a/post/new1", published_at: Time.current))

    assert_equal [ old ], PlayRequest.expired.to_a
    assert_not_includes PlayRequest.open, old

    assert_difference -> { PlayRequest.count }, -1 do
      CleanupExpiredPlayRequestsJob.perform_now
    end
    assert PlayRequest.exists?(fresh.id)
  end
end
