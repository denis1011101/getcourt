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
    extractor.define_singleton_method(:call) do |message:, screenshot:, allow_plain_quote: false|
      raise "Expected allow_plain_quote: true" unless allow_plain_quote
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
    assert_equal(
      [ [ { text: "Подписаться на @player", url: "https://www.threads.net/intent/follow?username=player" } ] ],
      @sent_messages.first[:buttons]
    )
    assert_includes @sent_messages.second[:text], "уже импортирована"
  end

  test "asks for city when missing and publishes once city is provided" do
    fetched = Social::ThreadsPostFetcher::Result.new(
      id: "17900099999",
      text: "Looking for a tennis coach this week",
      source_url: SOURCE
    )
    extractor = Object.new
    extractor.define_singleton_method(:call) do |message:, screenshot:, **|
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

  test "when Meta API cannot fetch post text or ID, asks for text or screenshot then publishes TEXT link_attachment quote" do
    failed_fetch = Social::ThreadsPostFetcher::Result.new(
      id: nil,
      text: nil,
      source_url: SOURCE,
      error: :api_unavailable
    )
    extractor = Object.new
    extractor.define_singleton_method(:call) do |message:, screenshot:, **|
      { kind: "slot", city: "Belgrade", sport: "Tennis", description: "Court slot today at 20:00" }
    end

    published_contents = []
    poster_factory = lambda do |content:, locale:, creation_id: nil, on_container_created: nil|
      published_contents << content
      poster = Object.new
      poster.define_singleton_method(:call_with_result) do
        on_container_created&.call("cid_link_1")
        Social::ThreadsPostingService::Result.new(
          post_id: "threads_link_post_1",
          creation_id: "cid_link_1",
          status: :published,
          retryable_new_container: false
        )
      end
      poster
    end

    with_env("THREADS_ACCESS_TOKEN" => "tok", "THREADS_USER_ID" => "gc_id", "APP_HOST" => "getcourt.co") do
      with_telegram_stub do
        stub_singleton(Social::ThreadsPostFetcher, :call, ->(_url) { failed_fetch }) do
          stub_singleton(Ai::ThreadsPostDraft, :new, -> { extractor }) do
            stub_singleton(Social::ThreadsPostingService, :new, poster_factory) do
              assert_no_difference("PlayRequest.count") do
                Telegram::Flows::ThreadsPlayRequestFlow.handle_message(
                  private_message(chat_id: "10001", text: SOURCE)
                )
              end

              assert_includes @sent_messages.last[:text], "процитирую оригинал в Threads по ссылке"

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

    assert_equal 1, published_contents.size
    content = published_contents.first
    assert_equal :quote_link, content.mode
    assert_nil content.image_url
    assert_equal SOURCE, content.link_attachment
    assert_equal "Belgrade", content.topic_tag
    assert_equal 1, SocialPost.where(network: "threads", kind: "play_request_quote").where.not(posted_at: nil).count
    assert_includes @sent_messages.last[:text], "по ссылке"
    assert_includes @sent_messages.last[:text], "threads_link_post_1"
    assert_equal(
      [ [ { text: "Подписаться на @player", url: "https://www.threads.net/intent/follow?username=player" } ] ],
      @sent_messages.last[:buttons]
    )
  end

  test "falls back to regular PNG card post with original link when quoting is rejected by Meta" do
    City.create!(name: "Yekaterinburg", asciiname: "Yekaterinburg", country_code: "RU", population: 1_500_000)
    failed_fetch = Social::ThreadsPostFetcher::Result.new(id: nil, text: nil, source_url: SOURCE, error: :api_unavailable)
    extractor = Object.new
    extractor.define_singleton_method(:call) do |**|
      { kind: "partner", city: "Yekaterinburg", sport: "Tennis", description: "Looking for a tennis partner" }
    end

    attempts = []
    poster_factory = lambda do |content:, locale:, creation_id: nil, on_container_created: nil|
      attempts << content
      poster = Object.new
      if attempts.size == 1
        poster.define_singleton_method(:call_with_result) do
          Social::ThreadsPostingService::Result.new(
            status: :create_failed,
            retryable_new_container: true,
            quote_rejected: true,
            error: "Quoting disabled by author"
          )
        end
      else
        poster.define_singleton_method(:call_with_result) do
          on_container_created&.call("cid_fallback_1")
          Social::ThreadsPostingService::Result.new(
            post_id: "threads_fallback_post_1",
            creation_id: "cid_fallback_1",
            status: :published,
            retryable_new_container: false
          )
        end
      end
      poster
    end

    with_env("THREADS_ACCESS_TOKEN" => "tok", "THREADS_USER_ID" => "gc_id", "APP_HOST" => "getcourt.co") do
      with_telegram_stub do
        stub_singleton(Social::ThreadsPostFetcher, :call, ->(_url) { failed_fetch }) do
          stub_singleton(Ai::ThreadsPostDraft, :new, -> { extractor }) do
            stub_singleton(Social::ThreadsPostingService, :new, poster_factory) do
              assert_difference("PlayRequest.count", 1) do
                Telegram::Flows::ThreadsPlayRequestFlow.handle_message(
                  private_message(chat_id: "10001", text: "#{SOURCE}\nИщу партнёра в Екатеринбурге")
                )
              end

              # Resending after fallback card publication must report card post, not quote.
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

    assert_equal [ :quote_link, :fallback_card ], attempts.map(&:mode)
    fallback = attempts.last
    assert_includes fallback.image_url, "/share-card"
    assert_equal "Yekaterinburg", fallback.topic_tag
    assert_includes fallback.text(locale: :en, limit: 500), SOURCE
    assert_includes @sent_messages.first[:text], "обычный пост с карточкой"
    assert_includes @sent_messages.first[:text], "threads_fallback_post_1"
    assert_nil @sent_messages.first[:buttons]
    assert_includes @sent_messages.second[:text], "как карточка со ссылкой на оригинал"
    assert_includes @sent_messages.second[:text], "threads_fallback_post_1"
    assert_not_includes @sent_messages.second[:text], "fallback:"
    assert_not_includes @sent_messages.second[:text], "процитирована"
  end

  test "does not fall back to regular card on transient create_container timeout" do
    failed_fetch = Social::ThreadsPostFetcher::Result.new(id: nil, text: nil, source_url: SOURCE, error: :api_unavailable)
    extractor = Object.new
    extractor.define_singleton_method(:call) do |**|
      { kind: "partner", city: "Yekaterinburg", sport: "Tennis", description: "Looking for a tennis partner" }
    end

    attempts = []
    poster_factory = lambda do |content:, locale:, creation_id: nil, on_container_created: nil|
      attempts << content.mode
      poster = Object.new
      poster.define_singleton_method(:call_with_result) do
        Social::ThreadsPostingService::Result.new(
          status: :create_failed,
          retryable_new_container: true,
          quote_rejected: false,
          error: "Net::ReadTimeout"
        )
      end
      poster
    end

    with_env("THREADS_ACCESS_TOKEN" => "tok", "THREADS_USER_ID" => "gc_id", "APP_HOST" => "getcourt.co") do
      with_telegram_stub do
        stub_singleton(Social::ThreadsPostFetcher, :call, ->(_url) { failed_fetch }) do
          stub_singleton(Ai::ThreadsPostDraft, :new, -> { extractor }) do
            stub_singleton(Social::ThreadsPostingService, :new, poster_factory) do
              assert_difference("PlayRequest.count", 1) do
                Telegram::Flows::ThreadsPlayRequestFlow.handle_message(
                  private_message(chat_id: "10001", text: "#{SOURCE}\nИщу партнёра в Екатеринбурге")
                )
              end
            end
          end
        end
      end
    end

    assert_equal [ :quote_link ], attempts
    assert_equal 0, SocialPost.count
    assert_includes @sent_messages.last[:text], "Не удалось опубликовать"
  end

  test "concurrent delivery during container status polling does not touch or delete dedup claim" do
    City.create!(name: "Yekaterinburg", asciiname: "Yekaterinburg", country_code: "RU", population: 1_500_000)
    fetched = Social::ThreadsPostFetcher::Result.new(
      id: "17900088888",
      text: "Looking for a tennis partner in Yekaterinburg",
      source_url: SOURCE
    )
    extractor = Object.new
    extractor.define_singleton_method(:call) do |**|
      { kind: "partner", city: "Yekaterinburg", sport: "Tennis", description: "Looking for a tennis partner" }
    end

    service_calls = 0
    poster_factory = lambda do |content:, locale:, creation_id: nil, on_container_created: nil|
      service_calls += 1
      poster = Object.new
      poster.define_singleton_method(:call_with_result) do
        on_container_created&.call("cid_live_1")

        # Simulate a second concurrent delivery arriving while container polling is in progress.
        Telegram::Flows::ThreadsPlayRequestFlow.handle_message(
          {
            "chat" => { "id" => 10001, "type" => "private" },
            "from" => { "id" => 10001 },
            "text" => SOURCE
          }
        )

        # Dedup record must still exist with active lease after the concurrent delivery returned.
        live_post = SocialPost.find_by!(network: "threads", kind: "play_request_quote", dedup_key: "source:#{SOURCE}")
        raise "Expected leased container token" unless live_post.external_post_id.start_with?("container:cid_live_1:")

        Social::ThreadsPostingService::Result.new(
          post_id: "threads_post_single",
          creation_id: "cid_live_1",
          status: :published,
          retryable_new_container: false
        )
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
            end
          end
        end
      end
    end

    assert_equal 1, service_calls
    completed = SocialPost.find_by!(network: "threads", kind: "play_request_quote", dedup_key: "source:#{SOURCE}")
    assert completed.posted_at.present?
    assert_equal "threads_post_single", completed.external_post_id
    assert_includes @sent_messages.first[:text], "уже выполняется"
    assert_includes @sent_messages.second[:text], "threads_post_single"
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
              assert_equal "pending:cid_timeout_42", pending_post.external_post_id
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

  test "publishes plain AI quote without PlayRequest or city prompt, attaches follow button, and deduplicates repeats" do
    fetched = Social::ThreadsPostFetcher::Result.new(
      id: "17900044444",
      text: "Утренний грунт после дождя пахнет невероятно",
      source_url: SOURCE
    )
    extractor = Object.new
    extractor.define_singleton_method(:call) do |message:, screenshot:, allow_plain_quote: false|
      raise "Expected allow_plain_quote: true" unless allow_plain_quote

      {
        post_type: "plain_quote",
        sport: "Tennis",
        description: "Атмосферный утренний грунт после дождя — ради таких кадров и любим теннис."
      }
    end

    published_contents = []
    poster_factory = lambda do |content:, locale:, creation_id: nil, on_container_created: nil|
      published_contents << content
      poster = Object.new
      poster.define_singleton_method(:call_with_result) do
        on_container_created&.call("cid_plain_1")
        Social::ThreadsPostingService::Result.new(
          post_id: "threads_plain_777",
          creation_id: "cid_plain_1",
          status: :published,
          retryable_new_container: false
        )
      end
      poster
    end

    with_env("THREADS_ACCESS_TOKEN" => "tok", "THREADS_USER_ID" => "gc_id", "APP_HOST" => "getcourt.co") do
      with_telegram_stub do
        stub_singleton(Social::ThreadsPostFetcher, :call, ->(_url) { fetched }) do
          stub_singleton(Ai::ThreadsPostDraft, :new, -> { extractor }) do
            stub_singleton(Social::ThreadsPostingService, :new, poster_factory) do
              assert_no_difference("PlayRequest.count") do
                assert Telegram::Flows::ThreadsPlayRequestFlow.handle_message(
                  private_message(chat_id: "10001", text: SOURCE)
                )
              end

              # Repeat link must be deduplicated without calling AI or publishing again.
              assert_no_difference([ "PlayRequest.count", "SocialPost.count" ]) do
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
    content = published_contents.first
    assert_instance_of Social::Content::ThreadsPlainQuote, content
    assert_equal :quote_id, content.mode
    assert_equal "17900044444", content.quote_post_id
    assert_nil content.image_url
    assert_equal "Tennis", content.topic_tag
    assert_not_includes content.text(locale: :en, limit: 500), "getcourt.co"
    assert_equal 1, SocialPost.where(network: "threads", kind: "threads_plain_quote").where.not(posted_at: nil).count

    assert_includes @sent_messages.first[:text], "Обычная цитата опубликована"
    assert_includes @sent_messages.first[:text], "Тег: Tennis"
    assert_includes @sent_messages.first[:text], "threads_plain_777"
    assert_equal(
      [ [ { text: "Подписаться на @player", url: "https://www.threads.net/intent/follow?username=player" } ] ],
      @sent_messages.first[:buttons]
    )
    assert_includes @sent_messages.second[:text], "уже был процитирован"
  end

  test "publishes plain AI quote via link_attachment when Meta API cannot fetch post ID and resumes on timeout" do
    failed_fetch = Social::ThreadsPostFetcher::Result.new(id: nil, text: nil, source_url: SOURCE, error: :api_unavailable)
    extractor = Object.new
    extractor.define_singleton_method(:call) do |**|
      {
        post_type: "plain_quote",
        description: "Красивый розыгрыш с выходом к сетке."
      }
    end

    attempts = []
    poster_factory = lambda do |content:, locale:, creation_id: nil, on_container_created: nil|
      attempts << [ content, creation_id ]
      poster = Object.new
      if attempts.size == 1
        poster.define_singleton_method(:call_with_result) do
          on_container_created&.call("cid_plain_timeout")
          Social::ThreadsPostingService::Result.new(
            creation_id: "cid_plain_timeout",
            status: :uncertain,
            retryable_new_container: false,
            error: "Net::ReadTimeout"
          )
        end
      else
        poster.define_singleton_method(:call_with_result) do
          Social::ThreadsPostingService::Result.new(
            post_id: "threads_plain_recovered",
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
        stub_singleton(Social::ThreadsPostFetcher, :call, ->(_url) { failed_fetch }) do
          stub_singleton(Ai::ThreadsPostDraft, :new, -> { extractor }) do
            stub_singleton(Social::ThreadsPostingService, :new, poster_factory) do
              assert_no_difference("PlayRequest.count") do
                Telegram::Flows::ThreadsPlayRequestFlow.handle_message(
                  private_message(chat_id: "10001", text: "#{SOURCE}\nКрасивый розыгрыш с выходом к сетке")
                )
              end

              pending = SocialPost.find_by!(network: "threads", kind: "threads_plain_quote", dedup_key: "source:#{SOURCE}")
              assert_nil pending.posted_at
              assert_equal "pending:cid_plain_timeout", pending.external_post_id
              assert_includes @sent_messages.last[:text], "без создания дубля"

              # Retry resending the link resumes the same container without calling AI again.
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

    assert_equal 2, attempts.size
    first_content, first_cid = attempts.first
    second_content, second_cid = attempts.second
    assert_instance_of Social::Content::ThreadsPlainQuote, first_content
    assert_equal :quote_link, first_content.mode
    assert_equal SOURCE, first_content.link_attachment
    assert_nil first_content.topic_tag
    assert_nil first_cid
    assert_nil second_content
    assert_equal "cid_plain_timeout", second_cid

    completed = SocialPost.find_by!(network: "threads", kind: "threads_plain_quote", dedup_key: "source:#{SOURCE}")
    assert completed.posted_at.present?
    assert_equal "threads_plain_recovered", completed.external_post_id
    assert_includes @sent_messages.last[:text], "threads_plain_recovered"
    assert_not_includes @sent_messages.last[:text], "Тег:"
    assert_equal(
      [ [ { text: "Подписаться на @player", url: "https://www.threads.net/intent/follow?username=player" } ] ],
      @sent_messages.last[:buttons]
    )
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
    stub_singleton(
      Telegram::Api,
      :send_simple,
      ->(chat_id, text, **opts) { @sent_messages << { chat_id: chat_id, text: text, buttons: nil, opts: opts } }
    ) do
      stub_singleton(
        Telegram::Api,
        :send_with_buttons,
        ->(chat_id, text, buttons, **opts) { @sent_messages << { chat_id: chat_id, text: text, buttons: buttons, opts: opts } },
        &block
      )
    end
  end

  def with_env(vars)
    old = vars.keys.index_with { |k| ENV[k] }
    vars.each { |k, v| v.nil? ? ENV.delete(k) : ENV[k] = v }
    yield
  ensure
    old.each { |k, v| v.nil? ? ENV.delete(k) : ENV[k] = v }
  end
end
