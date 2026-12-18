# frozen_string_literal: true

require "test_helper"

class Social::ThreadsPostingServiceTest < ActiveSupport::TestCase
  test "waits for IMAGE container FINISHED status then publishes quote with quote_post_id and English city topic_tag" do
    user = User.create!(email: "threads-quote-test@example.com", name: "Denis")
    city = City.create!(name: "Yekaterinburg", asciiname: "Yekaterinburg", country_code: "RU", population: 1_500_000)
    play_request = PlayRequest.create!(
      user: user,
      kind: "partner",
      city: "Екатеринбург",
      city_record: city,
      sport: "Tennis",
      skill_level: nil,
      description: "Looking for a hitting partner tomorrow evening",
      source_url: "https://www.threads.com/@author/post/ABC123",
      published_at: Time.current
    )

    content = Social::Content::PlayRequestQuote.new(play_request, quote_post_id: "1789000111222")
    assert_equal "Yekaterinburg", content.topic_tag

    posted_requests = []
    status_checks = []
    sleeps = []
    recorded_containers = []
    status_responses = [ ok_response('{"status":"IN_PROGRESS"}'), ok_response('{"status":"FINISHED"}') ]
    create_response = ok_response('{"id":"creation_42"}')
    publish_response = ok_response('{"id":"published_99"}')

    with_env("THREADS_ACCESS_TOKEN" => "tok", "THREADS_USER_ID" => "user_1", "APP_HOST" => "getcourt.co") do
      service = Social::ThreadsPostingService.new(
        content: content,
        locale: :en,
        on_container_created: ->(cid) { recorded_containers << cid },
        poll_intervals: [ 1, 2 ],
        sleeper: ->(sec) { sleeps << sec }
      )
      service.define_singleton_method(:post_form) do |uri, params|
        posted_requests << [ uri.to_s, params ]
        uri.to_s.end_with?("/threads") ? create_response : publish_response
      end
      service.define_singleton_method(:http_get) do |uri|
        status_checks << uri.to_s
        status_responses.shift
      end

      result = service.call_with_result
      assert result.published?
      assert_equal "published_99", result.post_id
      assert_equal "creation_42", result.creation_id
    end

    assert_equal [ "creation_42" ], recorded_containers
    assert_equal 2, status_checks.size
    assert_includes status_checks.first, "/v1.0/creation_42?"
    assert_equal [ 1 ], sleeps

    assert_equal 2, posted_requests.size
    create_uri, create_params = posted_requests.first
    assert_equal "https://graph.threads.net/v1.0/user_1/threads", create_uri
    assert_equal "IMAGE", create_params[:media_type]
    assert_equal "https://getcourt.co/play_requests/#{play_request.id}/share-card", create_params[:image_url]
    assert_equal "1789000111222", create_params[:quote_post_id]
    assert_equal "Yekaterinburg", create_params[:topic_tag]
    assert_includes create_params[:text], "https://getcourt.co/play_requests/#{play_request.id}"
    assert_not_includes create_params[:text], "Beginner"
    assert_not_includes create_params[:text], "Intermediate"

    publish_uri, publish_params = posted_requests.last
    assert_equal "https://graph.threads.net/v1.0/user_1/threads_publish", publish_uri
    assert_equal "creation_42", publish_params[:creation_id]
  end

  test "includes skill level in text when present while keeping topic_tag strictly city only" do
    user = User.create!(email: "threads-quote-level@example.com", name: "Denis")
    play_request = PlayRequest.create!(
      user: user,
      kind: "coach",
      city: "St. Petersburg",
      sport: "Padel",
      skill_level: "intermediate",
      description: "Looking for a padel coach",
      source_url: "https://www.threads.com/@author/post/XYZ789",
      published_at: Time.current
    )

    content = Social::Content::PlayRequestQuote.new(play_request, quote_post_id: "999")
    assert_equal "St Petersburg", content.topic_tag
    text = content.text(locale: :en, limit: 500)
    assert_includes text, "Intermediate"
    assert_includes text, "/play_requests/#{play_request.id}"
  end

  test "renders localized English quote headlines for equipment and coaching kinds" do
    user = User.create!(email: "threads-quote-new-kinds@example.com", name: "Denis")
    equipment = PlayRequest.create!(
      user: user,
      kind: "equipment",
      city: "Yekaterinburg",
      sport: "Tennis",
      description: "Selling Wilson Blade 98",
      source_url: "https://www.threads.com/@author/post/EQUIP1",
      published_at: Time.current
    )
    coaching = PlayRequest.create!(
      user: user,
      kind: "coaching",
      city: "Yekaterinburg",
      sport: "Padel",
      description: "Offering private padel lessons",
      source_url: "https://www.threads.com/@author/post/COACH1",
      published_at: Time.current
    )

    assert_includes Social::Content::PlayRequestQuote.new(equipment, quote_post_id: "1").text(locale: :en, limit: 500), "Selling equipment"
    assert_includes Social::Content::PlayRequestQuote.new(coaching, quote_post_id: "2").text(locale: :en, limit: 500), "Offering coaching"
  end

  test "posts TEXT quote via link_attachment when quote_post_id is absent and polls container status" do
    user = User.create!(email: "threads-link-quote@example.com", name: "Denis")
    play_request = PlayRequest.create!(
      user: user,
      kind: "partner",
      city: "Saint Petersburg",
      sport: "Tennis",
      skill_level: nil,
      description: "Looking for a tennis partner",
      source_url: "https://www.threads.com/share/ETWeT6Bwi",
      published_at: Time.current
    )

    content = Social::Content::PlayRequestQuote.new(play_request, mode: :quote_link)
    assert_nil content.image_url
    assert_nil content.quote_post_id
    assert_equal "https://www.threads.com/share/ETWeT6Bwi", content.link_attachment
    assert_equal "Saint Petersburg", content.topic_tag

    posted_requests = []
    status_checks = []
    create_response = ok_response('{"id":"link_cid_1"}')
    status_response = ok_response('{"status":"FINISHED"}')
    publish_response = ok_response('{"id":"link_post_99"}')

    with_env("THREADS_ACCESS_TOKEN" => "tok", "THREADS_USER_ID" => "user_1", "APP_HOST" => "getcourt.co") do
      service = Social::ThreadsPostingService.new(content: content, locale: :en, poll_intervals: [], sleeper: ->(_) { })
      service.define_singleton_method(:post_form) do |uri, params|
        posted_requests << [ uri.to_s, params ]
        uri.to_s.end_with?("/threads") ? create_response : publish_response
      end
      service.define_singleton_method(:http_get) do |uri|
        status_checks << uri.to_s
        status_response
      end

      result = service.call_with_result
      assert result.published?
      assert_equal "link_post_99", result.post_id
    end

    assert_equal 1, status_checks.size
    _, create_params = posted_requests.first
    assert_equal "TEXT", create_params[:media_type]
    assert_equal "https://www.threads.com/share/ETWeT6Bwi", create_params[:link_attachment]
    assert_equal "Saint Petersburg", create_params[:topic_tag]
    assert_nil create_params[:image_url]
    assert_nil create_params[:quote_post_id]
    assert_includes create_params[:text], "https://getcourt.co/play_requests/#{play_request.id}"
  end

  test "posts plain AI quote as TEXT with quote_post_id or link_attachment, city-then-sport topic_tag, and no GetCourt link" do
    City.create!(name: "Belgrade", asciiname: "Belgrade", country_code: "RS", population: 1_400_000)

    quote_by_id = Social::Content::ThreadsPlainQuote.new(
      source_url: "https://www.threads.com/@author/post/PRETTY1",
      description: "Атмосферный грунтовый корт на закате — идеальный вечер для тенниса.",
      quote_post_id: "17900033333",
      city: "Belgrade",
      sport: "Tennis"
    )
    assert_equal :quote_id, quote_by_id.mode
    assert_nil quote_by_id.image_url
    assert_equal "17900033333", quote_by_id.quote_post_id
    assert_nil quote_by_id.link_attachment
    assert_equal "Belgrade", quote_by_id.topic_tag
    assert_equal "Атмосферный грунтовый корт на закате — идеальный вечер для тенниса.", quote_by_id.text(locale: :en, limit: 500)
    assert_not_includes quote_by_id.text(locale: :en, limit: 500), "getcourt.co"

    sport_only = Social::Content::ThreadsPlainQuote.new(
      source_url: "https://www.threads.com/@author/post/PRETTY2",
      description: "Clean single-handed backhand winner down the line.",
      sport: "Tennis"
    )
    assert_equal :quote_link, sport_only.mode
    assert_equal "Tennis", sport_only.topic_tag
    assert_equal "https://www.threads.com/@author/post/PRETTY2", sport_only.link_attachment

    no_tag = Social::Content::ThreadsPlainQuote.new(
      source_url: "https://www.threads.com/@author/post/PRETTY3",
      description: "Great morning energy on court."
    )
    assert_nil no_tag.topic_tag

    posted_requests = []
    create_response = ok_response('{"id":"plain_cid_1"}')
    publish_response = ok_response('{"id":"plain_post_1"}')

    with_env("THREADS_ACCESS_TOKEN" => "tok", "THREADS_USER_ID" => "user_1") do
      service = Social::ThreadsPostingService.new(content: quote_by_id, locale: :en, poll_intervals: [], sleeper: ->(_) { })
      service.define_singleton_method(:post_form) do |uri, params|
        posted_requests << [ uri.to_s, params ]
        uri.to_s.end_with?("/threads") ? create_response : publish_response
      end

      result = service.call_with_result
      assert result.published?
      assert_equal "plain_post_1", result.post_id
    end

    _, create_params = posted_requests.first
    assert_equal "TEXT", create_params[:media_type]
    assert_equal "17900033333", create_params[:quote_post_id]
    assert_equal "Belgrade", create_params[:topic_tag]
    assert_nil create_params[:image_url]
    assert_nil create_params[:link_attachment]
  end

  test "builds fallback_card with share card image, PlayRequest link, original post link, and city topic_tag" do
    user = User.create!(email: "threads-fallback-card@example.com", name: "Denis")
    play_request = PlayRequest.create!(
      user: user,
      kind: "slot",
      city: "Yekaterinburg",
      sport: "Tennis",
      description: "Free slot at 19:00",
      source_url: "https://www.threads.com/@author/post/FALLBACK1",
      published_at: Time.current
    )

    with_env("APP_HOST" => "getcourt.co") do
      content = Social::Content::PlayRequestQuote.new(play_request, mode: :fallback_card)
      assert_equal "https://getcourt.co/play_requests/#{play_request.id}/share-card", content.image_url
      assert_nil content.quote_post_id
      assert_nil content.link_attachment
      assert_equal "Yekaterinburg", content.topic_tag
      text = content.text(locale: :en, limit: 500)
      assert_includes text, "https://getcourt.co/play_requests/#{play_request.id}"
      assert_includes text, "https://www.threads.com/@author/post/FALLBACK1"
    end
  end

  test "marks timeout during publish as uncertain and keeps creation_id for idempotent resume" do
    content = Struct.new(:image_url, :quote_post_id, :topic_tag) do
      def text(locale:, limit:) = "Hello"
    end.new(nil, "123", "Yekaterinburg")

    create_response = ok_response('{"id":"creation_77"}')

    with_env("THREADS_ACCESS_TOKEN" => "tok", "THREADS_USER_ID" => "user_1") do
      service = Social::ThreadsPostingService.new(content: content, locale: :en, poll_intervals: [], sleeper: ->(_) { })
      service.define_singleton_method(:post_form) do |uri, _params|
        raise Net::ReadTimeout, "execution expired" if uri.to_s.end_with?("/threads_publish")

        create_response
      end

      result = service.call_with_result
      assert_not result.published?
      assert result.uncertain?
      assert_equal false, result.retryable_new_container
      assert_equal "creation_77", result.creation_id
    end
  end

  test "resuming existing creation_id skips create_container and publishes idempotently" do
    content = Struct.new(:image_url, :quote_post_id, :topic_tag) do
      def text(locale:, limit:) = "Hello"
    end.new("https://getcourt.co/play_requests/1/share-card", "123", "Yekaterinburg")

    posted_uris = []
    status_response = ok_response('{"status":"PUBLISHED"}')
    publish_response = ok_response('{"id":"existing_post_555"}')

    with_env("THREADS_ACCESS_TOKEN" => "tok", "THREADS_USER_ID" => "user_1") do
      service = Social::ThreadsPostingService.new(
        content: content,
        locale: :en,
        creation_id: "creation_77",
        poll_intervals: [],
        sleeper: ->(_) { }
      )
      service.define_singleton_method(:http_get) { |_uri| status_response }
      service.define_singleton_method(:post_form) do |uri, _params|
        posted_uris << uri.to_s
        publish_response
      end

      result = service.call_with_result
      assert result.published?
      assert_equal "existing_post_555", result.post_id
      assert_equal [ "https://graph.threads.net/v1.0/user_1/threads_publish" ], posted_uris
    end
  end

  test "marks ERROR container status as retryable with a new container without publishing" do
    content = Struct.new(:image_url, :quote_post_id, :topic_tag) do
      def text(locale:, limit:) = "Hello"
    end.new("https://getcourt.co/play_requests/1/share-card", "123", "Yekaterinburg")

    create_response = ok_response('{"id":"creation_bad"}')
    error_status = ok_response('{"status":"ERROR","error_message":"IMAGE_FETCH_FAILED"}')
    publish_called = false

    with_env("THREADS_ACCESS_TOKEN" => "tok", "THREADS_USER_ID" => "user_1") do
      service = Social::ThreadsPostingService.new(content: content, locale: :en, poll_intervals: [], sleeper: ->(_) { })
      service.define_singleton_method(:post_form) do |uri, _params|
        publish_called = true if uri.to_s.end_with?("/threads_publish")
        create_response
      end
      service.define_singleton_method(:http_get) { |_uri| error_status }

      result = service.call_with_result
      assert_not result.published?
      assert_equal :error, result.status
      assert_equal true, result.retryable_new_container
      assert_equal false, publish_called
    end
  end

  test "returns nil and marks 400 create error as quote_rejected" do
    content = Struct.new(:image_url, :quote_post_id, :topic_tag) do
      def text(locale:, limit:) = "Hello"
    end.new(nil, "123", "Yekaterinburg")

    bad_request = Net::HTTPBadRequest.new("1.1", "400", "Bad Request")
    bad_request.define_singleton_method(:body) { '{"error":{"message":"Invalid quote_post_id"}}' }

    with_env("THREADS_ACCESS_TOKEN" => "tok", "THREADS_USER_ID" => "user_1") do
      service = Social::ThreadsPostingService.new(content: content, locale: :en)
      service.define_singleton_method(:post_form) { |_uri, _params| bad_request }

      result = service.call_with_result
      assert_nil result.post_id
      assert_equal :create_failed, result.status
      assert_equal true, result.retryable_new_container
      assert_equal true, result.quote_rejected?
    end
  end

  test "marks timeout and 5xx during create_container as transient without quote_rejected" do
    content = Struct.new(:image_url, :quote_post_id, :topic_tag) do
      def text(locale:, limit:) = "Hello"
    end.new(nil, "123", "Yekaterinburg")

    server_error = Net::HTTPInternalServerError.new("1.1", "500", "Internal Server Error")
    server_error.define_singleton_method(:body) { '{"error":{"message":"Server error"}}' }

    with_env("THREADS_ACCESS_TOKEN" => "tok", "THREADS_USER_ID" => "user_1") do
      timeout_service = Social::ThreadsPostingService.new(content: content, locale: :en)
      timeout_service.define_singleton_method(:post_form) { |_uri, _params| raise Net::ReadTimeout, "execution expired" }
      timeout_result = timeout_service.call_with_result
      assert_equal :create_failed, timeout_result.status
      assert_equal true, timeout_result.retryable_new_container
      assert_equal false, timeout_result.quote_rejected?

      error_service = Social::ThreadsPostingService.new(content: content, locale: :en)
      error_service.define_singleton_method(:post_form) { |_uri, _params| server_error }
      error_result = error_service.call_with_result
      assert_equal :create_failed, error_result.status
      assert_equal true, error_result.retryable_new_container
      assert_equal false, error_result.quote_rejected?
    end
  end

  private

  def ok_response(body)
    res = Net::HTTPOK.new("1.1", "200", "OK")
    res.define_singleton_method(:body) { body }
    res
  end

  def with_env(vars)
    old = vars.keys.index_with { |k| ENV[k] }
    vars.each { |k, v| v.nil? ? ENV.delete(k) : ENV[k] = v }
    yield
  ensure
    old.each { |k, v| v.nil? ? ENV.delete(k) : ENV[k] = v }
  end
end
