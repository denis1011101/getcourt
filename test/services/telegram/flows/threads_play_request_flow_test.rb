# frozen_string_literal: true

require "test_helper"

class Telegram::Flows::ThreadsPlayRequestFlowTest < ActiveSupport::TestCase
  SOURCE = "https://www.threads.com/@player/post/DDzbnVKx57R"

  setup do
    @memory_cache = ActiveSupport::Cache::MemoryStore.new
    @original_cache = Rails.cache
    Rails.cache = @memory_cache

    @admin = User.create!(
      email: "denis-admin@example.com",
      name: "Denis",
      admin: true,
      telegram_chat_id: "10001",
      telegram_locale: "ru"
    )
    @stranger = User.create!(
      email: "stranger@example.com",
      name: "Stranger",
      admin: false,
      telegram_chat_id: "99999",
      telegram_locale: "ru"
    )
    @sent_messages = []
  end

  teardown do
    Rails.cache = @original_cache
  end

  test "ignores Threads link from untrusted sender" do
    with_env("THREADS_TELEGRAM_ALLOWED_CHAT_IDS" => nil, "TELEGRAM_ADMIN_CHAT_ID" => nil) do
      handled = with_telegram_stub do
        Telegram::Flows::ThreadsPlayRequestFlow.handle_message(
          private_message(chat_id: "99999", text: SOURCE)
        )
      end

      assert_equal false, handled
      assert_equal 0, PlayRequest.count
      assert_empty @sent_messages
    end
  end

  test "creates PlayRequest and publishes quote post with English city tag, and deduplicates repeats" do
    City.create!(name: "Yekaterinburg", asciiname: "Yekaterinburg", country_code: "RU", population: 1_500_000)
    fetched = Social::ThreadsPostFetcher::Result.new(
      id: "17900012345",
      text: "Ищу партнёра по теннису в Екатеринбурге на завтра вечером",
      source_url: SOURCE
    )
    extractor = Object.new
    extractor.define_singleton_method(:call) do |message:, screenshot:|
      raise "Expected fetched text" unless message.include?("Екатеринбурге")
      raise "Expected nil screenshot" unless screenshot.nil?

      { kind: "partner", city: "Yekaterinburg", sport: "Tennis", description: "Looking for a tennis partner tomorrow evening" }
    end

    published_contents = []
    poster_factory = lambda do |content:, locale:, creation_id: nil, on_container_created: nil|
      published_contents << [ content, locale, creation_id ]
      poster = Object.new
      poster.define_singleton_method(:call_with_result) do
        on_container_created&.call("cid_1")
        Social::ThreadsPostingService::Result.new(post_id: "threads_post_777", creation_id: "cid_1", status: :published, retryable_new_container: false)
      end
      poster
    end

    with_env("THREADS_ACCESS_TOKEN" => "tok", "THREADS_USER_ID" => "gc_id", "APP_HOST" => "getcourt.co") do
      with_telegram_stub do
        stub_singleton(Social::ThreadsPostFetcher, :call, ->(_url) { fetched }) do
          stub_singleton(Ai::ThreadsPostDraft, :new, -> { extractor }) do
            stub_singleton(Social::ThreadsPostingService, :new, poster_factory) do
              assert_difference("PlayRequest.count", 1) do
                assert Telegram::Flows::ThreadsPlayRequestFlow.handle_message(
                  private_message(chat_id: "10001", text: SOURCE)
                )
              end

              # Resending the exact same URL must not create another PlayRequest or quote again.
              assert_no_difference("PlayRequest.count") do
                assert Telegram::Flows::ThreadsPlayRequestFlow.handle_message(
                  private_message(chat_id: "10001", text: SOURCE)
                )
              end
            end
          end
        end
      end
    end

    assert_equal 1, published_contents.size
    content, locale, creation_id = published_contents.first
    assert_equal :en, locale
    assert_nil creation_id
    assert_equal "17900012345", content.quote_post_id
    assert_equal "Yekaterinburg", content.topic_tag
    assert_nil content.play_request.skill_level
    assert_equal 1, SocialPost.where(network: "threads", kind: "play_request_quote").count
    assert_includes @sent_messages.first[:text], "Yekaterinburg"
    assert_includes @sent_messages.first[:text], "threads_post_777"
    assert_includes @sent_messages.second[:text], "уже импортирована"
  end

  test "asks for city when missing and publishes once city is provided" do
    fetched = Social::ThreadsPostFetcher::Result.new(
      id: "17900099999",
      text: "Looking for a tennis coach this week",
      source_url: SOURCE
    )
    extractor = Object.new
    extractor.define_singleton_method(:call) do |message:, screenshot:|
      { kind: "coach", sport: "Tennis", description: "Looking for a tennis coach this week" }
    end

    published = []
    poster_factory = lambda do |content:, locale:, creation_id: nil, on_container_created: nil|
      published << content
      poster = Object.new
      poster.define_singleton_method(:call_with_result) do
        on_container_created&.call("cid_2")
        Social::ThreadsPostingService::Result.new(post_id: "threads_post_888", creation_id: "cid_2", status: :published, retryable_new_container: false)
      end
      poster
    end

    with_env("THREADS_ACCESS_TOKEN" => "tok", "THREADS_USER_ID" => "gc_id", "APP_HOST" => "getcourt.co") do
      with_telegram_stub do
        stub_singleton(Social::ThreadsPostFetcher, :call, ->(_url) { fetched }) do
          stub_singleton(Ai::ThreadsPostDraft, :new, -> { extractor }) do
            stub_singleton(Social::ThreadsPostingService, :new, poster_factory) do
              assert_no_difference("PlayRequest.count") do
                Telegram::Flows::ThreadsPlayRequestFlow.handle_message(
                  private_message(chat_id: "10001", text: SOURCE)
                )
              end
              assert_includes @sent_messages.last[:text], "Город не определился"

              assert_difference("PlayRequest.count", 1) do
                Telegram::Flows::ThreadsPlayRequestFlow.handle_message(
                  private_message(chat_id: "10001", text: "Yekaterinburg")
                )
              end
            end
          end
        end
      end
    end

    assert_equal 1, published.size
    assert_equal "Yekaterinburg", published.first.topic_tag
    assert_equal "coach", published.first.play_request.kind
    assert_includes @sent_messages.last[:text], "threads_post_888"
  end

  test "when Meta API is unavailable, asks for text or screenshot, warns quoting is impossible, and creates PlayRequest without quoting" do
    failed_fetch = Social::ThreadsPostFetcher::Result.new(
      id: nil,
      text: nil,
      source_url: SOURCE,
      error: :api_unavailable
    )
    extractor = Object.new
    extractor.define_singleton_method(:call) do |message:, screenshot:|
      { kind: "slot", city: "Belgrade", sport: "Tennis", description: "Court slot today at 20:00" }
    end

    poster_called = false

    with_env("THREADS_ACCESS_TOKEN" => "tok", "THREADS_USER_ID" => "gc_id", "APP_HOST" => "getcourt.co") do
      with_telegram_stub do
        stub_singleton(Social::ThreadsPostFetcher, :call, ->(_url) { failed_fetch }) do
          stub_singleton(Ai::ThreadsPostDraft, :new, -> { extractor }) do
            stub_singleton(Social::ThreadsPostingService, :new, ->(**) { poster_called = true; raise "Should not quote" }) do
              assert_no_difference("PlayRequest.count") do
                Telegram::Flows::ThreadsPlayRequestFlow.handle_message(
                  private_message(chat_id: "10001", text: SOURCE)
                )
              end

              assert_includes @sent_messages.last[:text], "цитирование оригинала в Threads невозможно"

              assert_difference("PlayRequest.count", 1) do
                Telegram::Flows::ThreadsPlayRequestFlow.handle_message(
                  private_message(chat_id: "10001", text: "Отдам слот на корт сегодня в 20:00 в Белграде")
                )
              end
            end
          end
        end
      end
    end

    assert_equal false, poster_called
    assert_equal 0, SocialPost.count
    assert_includes @sent_messages.last[:text], "Цитирование в Threads не выполнено"
    assert_includes @sent_messages.last[:text], "/play_requests/"
  end

  test "does not create a fallback tennis partner request with raw contacts when Gemini fails" do
    fetched = Social::ThreadsPostFetcher::Result.new(
      id: "17900055555",
      text: "Ищу тренера по паделу в Москве, пишите @coach_contact или +79991234567",
      source_url: SOURCE
    )
    broken_extractor = Object.new
    broken_extractor.define_singleton_method(:call) { |**| raise Timeout::Error, "Gemini timed out" }

    with_env("THREADS_ACCESS_TOKEN" => "tok", "THREADS_USER_ID" => "gc_id", "APP_HOST" => "getcourt.co") do
      with_telegram_stub do
        stub_singleton(Social::ThreadsPostFetcher, :call, ->(_url) { fetched }) do
          stub_singleton(Ai::ThreadsPostDraft, :new, -> { broken_extractor }) do
            assert_no_difference([ "PlayRequest.count", "SocialPost.count" ]) do
              Telegram::Flows::ThreadsPlayRequestFlow.handle_message(
                private_message(chat_id: "10001", text: SOURCE)
              )
            end
          end
        end
      end
    end

    assert_includes @sent_messages.last[:text], "ИИ временно недоступен"
    assert_equal "awaiting_source", @memory_cache.read(Telegram::Flows::ThreadsPlayRequestFlow.cache_key("10001"))["step"]
  end

  test "on timeout after container creation, keeps container id and reuses it on retry without creating a duplicate" do
    fetched = Social::ThreadsPostFetcher::Result.new(
      id: "17900066666",
      text: "Looking for a padel coach in Yekaterinburg",
      source_url: SOURCE
    )
    extractor = Object.new
    extractor.define_singleton_method(:call) do |**|
      { kind: "coach", city: "Yekaterinburg", sport: "Padel", description: "Looking for a padel coach" }
    end

    attempts = []
    poster_factory = lambda do |content:, locale:, creation_id: nil, on_container_created: nil|
      attempts << creation_id
      poster = Object.new
      if attempts.size == 1
        poster.define_singleton_method(:call_with_result) do
          on_container_created&.call("cid_timeout_42")
          Social::ThreadsPostingService::Result.new(
            creation_id: "cid_timeout_42",
            status: :uncertain,
            retryable_new_container: false,
            error: "Net::ReadTimeout"
          )
        end
      else
        poster.define_singleton_method(:call_with_result) do
          Social::ThreadsPostingService::Result.new(
            post_id: "threads_post_recovered",
            creation_id: creation_id,
            status: :published,
            retryable_new_container: false
          )
        end
      end
      poster
    end

    with_env("THREADS_ACCESS_TOKEN" => "tok", "THREADS_USER_ID" => "gc_id", "APP_HOST" => "getcourt.co") do
      with_telegram_stub do
        stub_singleton(Social::ThreadsPostFetcher, :call, ->(_url) { fetched }) do
          stub_singleton(Ai::ThreadsPostDraft, :new, -> { extractor }) do
            stub_singleton(Social::ThreadsPostingService, :new, poster_factory) do
              assert_difference("PlayRequest.count", 1) do
                Telegram::Flows::ThreadsPlayRequestFlow.handle_message(
                  private_message(chat_id: "10001", text: SOURCE)
                )
              end

              pending_post = SocialPost.find_by!(network: "threads", kind: "play_request_quote", dedup_key: "source:#{SOURCE}")
              assert_nil pending_post.posted_at
              assert_equal "container:cid_timeout_42", pending_post.external_post_id
              assert_includes @sent_messages.last[:text], "без создания дубля"

              # Retry reuses cid_timeout_42 instead of creating a second container.
              assert_no_difference("PlayRequest.count") do
                Telegram::Flows::ThreadsPlayRequestFlow.handle_message(
                  private_message(chat_id: "10001", text: SOURCE)
                )
              end
            end
          end
        end
      end
    end

    assert_equal [ nil, "cid_timeout_42" ], attempts
    completed = SocialPost.find_by!(network: "threads", kind: "play_request_quote", dedup_key: "source:#{SOURCE}")
    assert completed.posted_at.present?
    assert_equal "threads_post_recovered", completed.external_post_id
    assert_includes @sent_messages.last[:text], "threads_post_recovered"
  end

  test "re-importing a quoted post after 24 hours does not delete expired request or create an unquoted orphan" do
    expired_request = PlayRequest.create!(
      user: @admin,
      kind: "partner",
      city: "Yekaterinburg",
      sport: "Tennis",
      description: "Yesterday's request",
      source_url: SOURCE,
      published_at: 2.days.ago
    )
    SocialPost.create!(
      network: "threads",
      kind: "play_request_quote",
      dedup_key: "source:#{SOURCE}",
      external_post_id: "old_quote_123",
      posted_at: 2.days.ago
    )

    fetched = Social::ThreadsPostFetcher::Result.new(id: "17900012345", text: "Post text", source_url: SOURCE)

    with_env("THREADS_ACCESS_TOKEN" => "tok", "THREADS_USER_ID" => "gc_id", "APP_HOST" => "getcourt.co") do
      with_telegram_stub do
        stub_singleton(Social::ThreadsPostFetcher, :call, ->(_url) { fetched }) do
          stub_singleton(Ai::ThreadsPostDraft, :new, -> { raise "AI should not be called" }) do
            assert_no_difference([ "PlayRequest.count", "SocialPost.count" ]) do
              Telegram::Flows::ThreadsPlayRequestFlow.handle_message(
                private_message(chat_id: "10001", text: SOURCE)
              )
            end
          end
        end
      end
    end

    assert PlayRequest.exists?(expired_request.id)
    assert_includes @sent_messages.last[:text], "old_quote_123"
    assert_includes @sent_messages.last[:text], "истекла"
  end

  test "does not publish a Threads quote for a closed PlayRequest on resend or mid-flow close" do
    closed_request = PlayRequest.create!(
      user: @admin,
      kind: "partner",
      city: "Yekaterinburg",
      sport: "Tennis",
      description: "Already found a partner",
      source_url: SOURCE,
      published_at: 1.hour.ago,
      closed_at: 10.minutes.ago
    )
    fetched = Social::ThreadsPostFetcher::Result.new(id: "17900077777", text: "Looking for partner", source_url: SOURCE)

    with_env("THREADS_ACCESS_TOKEN" => "tok", "THREADS_USER_ID" => "gc_id", "APP_HOST" => "getcourt.co") do
      with_telegram_stub do
        stub_singleton(Social::ThreadsPostFetcher, :call, ->(_url) { fetched }) do
          stub_singleton(Ai::ThreadsPostDraft, :new, -> { raise "AI should not be called for closed request" }) do
            stub_singleton(Social::ThreadsPostingService, :new, ->(**) { raise "Threads publish should not be called for closed request" }) do
              assert_no_difference([ "PlayRequest.count", "SocialPost.count" ]) do
                Telegram::Flows::ThreadsPlayRequestFlow.handle_message(
                  private_message(chat_id: "10001", text: SOURCE)
                )
              end
            end
          end
        end
      end
    end

    assert_includes @sent_messages.last[:text], "закрыта"
    assert_includes @sent_messages.last[:text], "/play_requests/#{closed_request.id}"

    # Also verify mid-flow guard (e.g., request closed while waiting for city reply).
    @memory_cache.write(
      Telegram::Flows::ThreadsPlayRequestFlow.cache_key("10001"),
      {
        "step" => "awaiting_city",
        "source_url" => SOURCE,
        "quote_post_id" => "17900077777",
        "draft" => { "kind" => "partner", "sport" => "Tennis", "description" => "Looking for partner" }
      }
    )

    with_env("THREADS_ACCESS_TOKEN" => "tok", "THREADS_USER_ID" => "gc_id", "APP_HOST" => "getcourt.co") do
      with_telegram_stub do
        stub_singleton(Social::ThreadsPostingService, :new, ->(**) { raise "Threads publish should not be called for closed request" }) do
          assert_no_difference([ "PlayRequest.count", "SocialPost.count" ]) do
            Telegram::Flows::ThreadsPlayRequestFlow.handle_message(
              private_message(chat_id: "10001", text: "Yekaterinburg")
            )
          end
        end
      end
    end

    assert_includes @sent_messages.last[:text], "закрыта"
  end

  private

  def private_message(chat_id:, text:)
    {
      "chat" => { "id" => chat_id.to_i, "type" => "private" },
      "from" => { "id" => chat_id.to_i },
      "text" => text
    }
  end

  def with_telegram_stub(&block)
    stub_singleton(Telegram::Api, :send_simple, ->(chat_id, text, **opts) { @sent_messages << { chat_id: chat_id, text: text, opts: opts } }, &block)
  end

  def with_env(vars)
    old = vars.keys.index_with { |k| ENV[k] }
    vars.each { |k, v| v.nil? ? ENV.delete(k) : ENV[k] = v }
    yield
  ensure
    old.each { |k, v| v.nil? ? ENV.delete(k) : ENV[k] = v }
  end
end
