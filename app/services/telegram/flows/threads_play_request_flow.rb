# frozen_string_literal: true

require "marcel"
require "securerandom"
require "uri"

module Telegram
  module Flows
    # Trusted-sender Telegram flow:
    # Share a public Threads post URL -> fetch post text + numeric ID via Meta API ->
    # extract PlayRequest attributes via Ai::ThreadsPostDraft -> ask for city if missing ->
    # create PlayRequest -> publish on Threads (quote by ID + card -> quote by link -> card fallback).
    class ThreadsPlayRequestFlow
      SESSION_TTL = 30.minutes
      CLAIM_TIMEOUT = 30.minutes
      CLAIM_PREFIX = "claim:"
      CONTAINER_PREFIX = "container:"
      CONTAINER_FALLBACK_PREFIX = "container_fallback:"
      PENDING_PREFIX = "pending:"
      PENDING_FALLBACK_PREFIX = "pending_fallback:"
      FALLBACK_POST_PREFIX = "fallback:"
      QUOTE_KINDS = %w[play_request_quote threads_plain_quote].freeze
      CANCEL_WORDS = %w[/cancel cancel отмена].freeze

      class << self
        def handle_message(message)
          new(message).handle
        end

        def cache_key(chat_id)
          "tg:threads_play_request:#{chat_id}"
        end

        def trusted_sender?(chat_id:, from_id: nil)
          ids = [ chat_id.to_s, from_id.to_s ].reject(&:blank?).uniq
          return false if ids.empty?

          allowed = configured_allowed_ids
          return ids.any? { |id| allowed.include?(id) } if allowed.any?

          admin_chat_id = ENV["TELEGRAM_ADMIN_CHAT_ID"].to_s.strip
          return true if admin_chat_id.present? && ids.include?(admin_chat_id)

          User.where(admin: true, telegram_chat_id: ids).exists?
        end

        private

        def configured_allowed_ids
          ENV["THREADS_TELEGRAM_ALLOWED_CHAT_IDS"].to_s.split(/[\s,]+/).reject(&:blank?)
        end
      end

      def initialize(message)
        @message = message.is_a?(Hash) ? message : {}
        @chat_id = (@message.dig("chat", "id") || @message.dig("from", "id")).to_s
        @from_id = (@message.dig("from", "id") || @chat_id).to_s
      end

      def handle
        return false if @chat_id.blank?
        return false if non_private_chat?

        raw_text = incoming_text
        source_url = PlayRequest.source_from(raw_text)
        state = read_state

        return false unless source_url.present? || state.present?
        return false unless self.class.trusted_sender?(chat_id: @chat_id, from_id: @from_id)

        if source_url.present?
          handle_new_link(source_url, raw_text)
          return true
        end

        if cancel_command?(raw_text)
          clear_state
          reply(:threads_import_cancelled)
          return true
        end

        return false if raw_text.start_with?("/")

        case state["step"]
        when "awaiting_source"
          handle_source_followup(state, raw_text)
        when "awaiting_city"
          handle_city_followup(state, raw_text)
        else
          clear_state
          false
        end
      rescue StandardError => e
        Rails.logger.error("[Telegram::Flows::ThreadsPlayRequestFlow] #{e.class}: #{e.message}\n#{e.backtrace.first(6).join("\n")}")
        reply(:processing_error)
        true
      end

      private

      def handle_new_link(source_url, raw_text)
        user = resolve_user
        unless user
          reply(:user_not_found)
          return
        end

        clear_state
        extra_text = strip_urls(raw_text)
        image_file_id = extract_image_file_id

        fetched = Social::ThreadsPostFetcher.call(source_url)
        canonical_url = fetched.source_url.presence || source_url
        quote_post_id = fetched.id.presence

        return if handle_existing_social_post(user: user, source_url: canonical_url, quote_post_id: quote_post_id)

        if (existing = active_play_request_for(user, canonical_url))
          handle_existing_request(existing, quote_post_id: quote_post_id)
          return
        end

        if (closed = closed_play_request_for(user, canonical_url))
          reply(:threads_import_closed, url: play_request_url_for(closed))
          return
        end

        combined_text = [ fetched.text, extra_text ].compact_blank.join("\n").strip

        if combined_text.blank? && image_file_id.blank?
          write_state(
            "step" => "awaiting_source",
            "source_url" => canonical_url,
            "quote_post_id" => quote_post_id,
            "fetch_error" => fetched.error&.to_s
          )
          key = quote_post_id.present? ? :threads_import_need_source : :threads_import_need_source_link_quote
          reply(key)
          return
        end

        extraction = extract_draft(text: combined_text, image_file_id: image_file_id)
        process_draft(
          user: user,
          source_url: canonical_url,
          quote_post_id: quote_post_id,
          extraction: extraction
        )
      end

      def handle_source_followup(state, raw_text)
        user = resolve_user
        unless user
          clear_state
          reply(:user_not_found)
          return true
        end

        image_file_id = extract_image_file_id
        clean_text = strip_urls(raw_text)
        if clean_text.blank? && image_file_id.blank?
          key = state["quote_post_id"].present? ? :threads_import_need_source : :threads_import_need_source_link_quote
          reply(key)
          return true
        end

        extraction = extract_draft(text: clean_text, image_file_id: image_file_id)
        process_draft(
          user: user,
          source_url: state["source_url"],
          quote_post_id: state["quote_post_id"].presence,
          extraction: extraction
        )
        true
      end

      def handle_city_followup(state, raw_text)
        user = resolve_user
        unless user
          clear_state
          reply(:user_not_found)
          return true
        end

        city = raw_text.squish
        if city.blank? || city.length > 100
          reply(:threads_import_ask_city)
          return true
        end

        draft = (state["draft"] || {}).symbolize_keys.merge(city: city)
        clear_state
        finalize_play_request(
          user: user,
          source_url: state["source_url"],
          quote_post_id: state["quote_post_id"].presence,
          draft: draft
        )
        true
      end

      def process_draft(user:, source_url:, quote_post_id:, extraction:)
        if extraction[:status] == :error
          write_state(
            "step" => "awaiting_source",
            "source_url" => source_url,
            "quote_post_id" => quote_post_id
          )
          reply(:threads_import_ai_failed)
          return
        end

        attrs = normalize_draft(extraction[:draft])
        if plain_quote_draft?(attrs)
          clear_state
          finalize_plain_quote(user: user, source_url: source_url, quote_post_id: quote_post_id, draft: attrs)
          return
        end

        if attrs[:kind].blank? || attrs[:sport].blank? || attrs[:description].blank?
          write_state(
            "step" => "awaiting_source",
            "source_url" => source_url,
            "quote_post_id" => quote_post_id
          )
          reply(:threads_import_extract_failed)
          return
        end

        if attrs[:city].blank?
          write_state(
            "step" => "awaiting_city",
            "source_url" => source_url,
            "quote_post_id" => quote_post_id,
            "draft" => attrs.stringify_keys
          )
          reply(:threads_import_ask_city)
          return
        end

        clear_state
        finalize_play_request(user: user, source_url: source_url, quote_post_id: quote_post_id, draft: attrs)
      end

      def finalize_play_request(user:, source_url:, quote_post_id:, draft:)
        return if handle_existing_social_post(user: user, source_url: source_url, quote_post_id: quote_post_id)

        play_request = create_or_reuse_play_request(user: user, source_url: source_url, draft: draft)
        unless play_request.persisted?
          reply(:threads_import_save_failed, errors: play_request.errors.full_messages.to_sentence)
          return
        end

        notify_new_city_if_needed(play_request)
        publish_and_report(play_request, quote_post_id: quote_post_id, already_existed: false)
      end

      def finalize_plain_quote(user:, source_url:, quote_post_id:, draft:)
        return if handle_existing_social_post(user: user, source_url: source_url, quote_post_id: quote_post_id)

        primary_mode = quote_post_id.present? ? :quote_id : :quote_link
        content = Social::Content::ThreadsPlainQuote.new(
          source_url: source_url,
          description: draft[:description],
          quote_post_id: quote_post_id,
          city: draft[:city],
          sport: draft[:sport],
          mode: primary_mode
        )
        tag = content.topic_tag

        unless Social::ThreadsPostingService.configured?
          reply(:threads_import_plain_not_configured)
          return
        end

        claim = acquire_social_post_claim(content)
        case claim[:status]
        when :already_published
          reply(:threads_import_plain_already_published, post_id: display_post_id(claim[:post_id]))
          return
        when :in_progress
          reply(:threads_import_plain_already_in_progress)
          return
        end

        resuming = claim[:status] == :resume_container
        result = run_threads_publish(content: content, claim: claim)

        if result.published?
          complete_social_post(claim, result.post_id)
          key = !resuming && primary_mode == :quote_link ? :threads_import_plain_published_link_quote : :threads_import_plain_published
          reply(
            key,
            tag_line: formatted_tag_line(tag),
            post_id: result.post_id,
            buttons: follow_buttons_for(content.source_url)
          )
          return
        end

        if result.uncertain?
          park_container_for_retry(claim)
          reply(:threads_import_plain_publish_uncertain)
          return
        end

        release_social_post(claim)
        reply(:threads_import_plain_publish_failed)
      end

      def handle_existing_social_post(user:, source_url:, quote_post_id:)
        social_post = find_quote_social_post(source_url)
        return false unless social_post

        if social_post.kind == "threads_plain_quote"
          return handle_existing_plain_quote_social_post(social_post, source_url: source_url)
        end

        active = active_play_request_for(user, source_url)

        if social_post.posted_at.present?
          reply_already_published(social_post.external_post_id, play_request: active)
          return true
        end

        token_info = parse_unpublished_token(social_post.external_post_id)
        if token_info[:creation_id].present?
          if token_info[:state] == :leased_container && social_post.updated_at >= CLAIM_TIMEOUT.ago
            if active
              reply(:threads_import_already_in_progress, url: play_request_url_for(active))
            else
              reply(:threads_import_publish_uncertain_expired)
            end
            return true
          end

          if active
            publish_and_report(active, quote_post_id: quote_post_id, already_existed: true)
            return true
          end

          return handle_pending_container_without_active_request(social_post, token_info)
        end

        if social_post.updated_at >= CLAIM_TIMEOUT.ago
          if active
            reply(:threads_import_already_in_progress, url: play_request_url_for(active))
          else
            reply(:threads_import_publish_uncertain_expired)
          end
          return true
        end

        false
      end

      def handle_existing_plain_quote_social_post(social_post, source_url:)
        if social_post.posted_at.present?
          reply(:threads_import_plain_already_published, post_id: display_post_id(social_post.external_post_id))
          return true
        end

        token_info = parse_unpublished_token(social_post.external_post_id)
        if token_info[:creation_id].present?
          if token_info[:state] == :leased_container && social_post.updated_at >= CLAIM_TIMEOUT.ago
            reply(:threads_import_plain_already_in_progress)
            return true
          end

          return resume_pending_plain_quote(social_post, token_info, source_url: source_url)
        end

        if social_post.updated_at >= CLAIM_TIMEOUT.ago
          reply(:threads_import_plain_already_in_progress)
          return true
        end

        false
      end

      def resume_pending_plain_quote(social_post, token_info, source_url:)
        unless Social::ThreadsPostingService.configured?
          reply(:threads_import_plain_not_configured)
          return true
        end

        claim = lock_existing_container(social_post, token_info)
        unless claim
          reply(:threads_import_plain_already_in_progress)
          return true
        end

        result = run_threads_publish(content: nil, claim: claim)
        if result.published?
          complete_social_post(claim, result.post_id)
          reply(
            :threads_import_plain_published,
            tag_line: "",
            post_id: result.post_id,
            buttons: follow_buttons_for(source_url)
          )
          return true
        end

        if result.uncertain?
          park_container_for_retry(claim)
          reply(:threads_import_plain_publish_uncertain)
          return true
        end

        release_social_post(claim)
        false
      end

      def handle_pending_container_without_active_request(social_post, token_info)
        claim = lock_existing_container(social_post, token_info)
        unless claim
          reply(:threads_import_publish_uncertain_expired)
          return true
        end

        status = Social::ThreadsPostingService.new(content: nil, locale: :en).container_status(claim[:creation_id])
        case status
        when "PUBLISHED"
          complete_social_post(claim, claim[:creation_id])
          reply_already_published(stored_published_id(claim[:creation_id], fallback: claim[:fallback]), play_request: nil)
          true
        when *Social::ThreadsPostingService::TERMINAL_CONTAINER_STATUSES
          release_social_post(claim)
          false
        else
          park_container_for_retry(claim)
          reply(:threads_import_publish_uncertain_expired)
          true
        end
      rescue StandardError
        park_container_for_retry(claim) if claim
        raise
      end

      def handle_existing_request(play_request, quote_post_id:)
        publish_and_report(play_request, quote_post_id: quote_post_id, already_existed: true)
      end

      def publish_and_report(play_request, quote_post_id:, already_existed:)
        primary_mode = quote_post_id.present? ? :quote_id : :quote_link
        content = Social::Content::PlayRequestQuote.new(play_request, quote_post_id: quote_post_id, mode: primary_mode)
        url = content.play_request_url
        tag = content.topic_tag

        existing_post = SocialPost.find_by(network: "threads", kind: content.kind, dedup_key: content.dedup_key)
        if existing_post&.posted_at.present?
          reply_already_published(existing_post.external_post_id, play_request: play_request)
          return
        end

        unless play_request.open?
          reply(:threads_import_closed, url: url)
          return
        end

        unless Social::ThreadsPostingService.configured?
          key = already_existed ? :threads_import_existing_not_configured : :threads_import_created_not_configured
          reply(key, url: url)
          return
        end

        claim = acquire_social_post_claim(content)
        case claim[:status]
        when :already_published
          reply_already_published(claim[:post_id], play_request: play_request)
          return
        when :in_progress
          reply(:threads_import_already_in_progress, url: url)
          return
        end

        resuming = claim[:status] == :resume_container
        result = run_threads_publish(content: content, claim: claim)

        if result.published?
          complete_social_post(claim, result.post_id)
          key = if claim[:fallback]
            :threads_import_published_fallback
          elsif !resuming && primary_mode == :quote_link
            :threads_import_published_link_quote
          else
            :threads_import_published
          end
          buttons = claim[:fallback] ? nil : follow_buttons_for(content.source_url)
          reply(key, url: url, tag: tag, post_id: result.post_id, buttons: buttons)
          return
        end

        if result.uncertain?
          park_container_for_retry(claim)
          reply(:threads_import_publish_uncertain, url: url)
          return
        end

        # Fall back to a regular card post ONLY when Meta explicitly rejected the quote
        # (4xx create rejection or container ERROR) — never on timeouts or 5xx network errors.
        if !resuming && result.quote_rejected?
          reset_claim_for_fallback(claim)
          fallback_content = Social::Content::PlayRequestQuote.new(play_request, mode: :fallback_card)
          fallback_result = run_threads_publish(content: fallback_content, claim: claim)

          if fallback_result.published?
            complete_social_post(claim, fallback_result.post_id)
            reply(:threads_import_published_fallback, url: url, tag: tag, post_id: fallback_result.post_id)
            return
          end

          if fallback_result.uncertain?
            park_container_for_retry(claim)
            reply(:threads_import_publish_uncertain, url: url)
            return
          end
        end

        release_social_post(claim)
        reply(:threads_import_publish_failed, url: url)
      end

      def run_threads_publish(content:, claim:)
        service = Social::ThreadsPostingService.new(
          content: content,
          locale: :en,
          creation_id: claim[:creation_id],
          on_container_created: ->(cid) { record_container_id(claim, cid) }
        )
        service.call_with_result
      rescue StandardError
        if claim[:token].to_s.start_with?(CLAIM_PREFIX)
          release_social_post(claim)
        else
          park_container_for_retry(claim)
        end
        raise
      end

      def create_or_reuse_play_request(user:, source_url:, draft:)
        PlayRequest.expired.where(user: user, source_url: source_url).delete_all
        if (existing = active_play_request_for(user, source_url))
          return existing
        end

        play_request = PlayRequest.new(
          user: user,
          source_url: source_url,
          kind: draft[:kind],
          city: draft[:city],
          sport: draft[:sport],
          skill_level: draft[:skill_level].presence,
          description: draft[:description],
          proposed_date: parse_date(draft[:proposed_date]),
          proposed_time: parse_time(draft[:proposed_time]),
          court_name: draft[:court_name].presence,
          published_at: Time.current
        )
        play_request.save
        play_request
      rescue ActiveRecord::RecordNotUnique
        existing = PlayRequest.find_by!(user: user, source_url: source_url)
        if existing.published_at.nil? && existing.closed_at.nil?
          existing.update(published_at: Time.current)
        end
        existing
      end

      def active_play_request_for(user, source_url)
        normalized = PlayRequest.source_from(source_url)
        return nil if normalized.blank?

        PlayRequest.open.find_by(user: user, source_url: normalized)
      end

      def closed_play_request_for(user, source_url)
        normalized = PlayRequest.source_from(source_url)
        return nil if normalized.blank?

        request = PlayRequest.find_by(user: user, source_url: normalized)
        request if request&.closed_at.present? && !request.expired?
      end

      def find_quote_social_post(source_url)
        normalized = PlayRequest.source_from(source_url)
        return nil if normalized.blank?

        SocialPost.find_by(network: "threads", kind: QUOTE_KINDS, dedup_key: "source:#{normalized}")
      end

      def play_request_url_for(play_request)
        Rails.application.routes.url_helpers.play_request_url(
          play_request,
          host: Social.app_host,
          protocol: "https"
        )
      end

      def extract_draft(text:, image_file_id:)
        draft = with_uploaded_screenshot(image_file_id) do |upload|
          Ai::ThreadsPostDraft.new.call(message: text.to_s, screenshot: upload, allow_plain_quote: true)
        end
        { status: :ok, draft: draft.is_a?(Hash) ? draft : {} }
      rescue StandardError => e
        Rails.logger.warn("[Telegram::Flows::ThreadsPlayRequestFlow] AI draft failed: #{e.class} #{e.message}")
        { status: :error, draft: {} }
      end

      def with_uploaded_screenshot(file_id)
        return yield(nil) if file_id.blank?

        downloaded = Telegram::Api.download_file(file_id)
        return yield(nil) unless downloaded

        tempfile, filename = downloaded
        mime = Marcel::MimeType.for(tempfile, name: filename)
        upload = ActionDispatch::Http::UploadedFile.new(
          tempfile: tempfile,
          filename: filename,
          type: mime
        )
        upload = nil unless Ai::ThreadsPostDraft.accepts?(upload)
        yield(upload)
      ensure
        if tempfile
          tempfile.close unless tempfile.closed?
          tempfile.unlink rescue nil
        end
      end

      def normalize_draft(draft)
        hash = draft.is_a?(Hash) ? draft.symbolize_keys : {}
        post_type = hash[:post_type].to_s
        post_type = nil unless %w[play_request plain_quote].include?(post_type)

        kind = hash[:kind].to_s
        kind = nil unless PlayRequest::KINDS.include?(kind)

        sport = hash[:sport].to_s
        sport = nil unless SportCatalog::SPORTS.include?(sport)

        skill_level = hash[:skill_level].to_s.strip
        skill_level = nil unless User::SKILL_LEVELS.include?(skill_level)

        description = hash[:description].to_s.squish.first(500).presence
        {
          post_type: post_type,
          kind: kind,
          city: hash[:city].to_s.squish.presence,
          sport: sport,
          skill_level: skill_level,
          description: description,
          proposed_date: hash[:proposed_date].presence,
          proposed_time: hash[:proposed_time].presence,
          court_name: hash[:court_name].to_s.squish.presence
        }
      end

      def plain_quote_draft?(attrs)
        attrs[:post_type] == "plain_quote" && attrs[:description].present?
      end

      def acquire_social_post_claim(content)
        token = "#{CLAIM_PREFIX}#{SecureRandom.uuid}"
        post = SocialPost.create!(
          network: "threads",
          kind: content.kind,
          dedup_key: content.dedup_key,
          external_post_id: token,
          posted_at: nil
        )
        { status: :claimed, record_id: post.id, token: token, creation_id: nil, fallback: false }
      rescue ActiveRecord::RecordNotUnique
        post = SocialPost.find_by!(network: "threads", kind: content.kind, dedup_key: content.dedup_key)
        return { status: :already_published, post_id: post.external_post_id } if post.posted_at?

        token_info = parse_unpublished_token(post.external_post_id)
        if token_info[:creation_id].present?
          locked = lock_existing_container(post, token_info)
          return locked || { status: :in_progress }
        end

        return { status: :in_progress } if post.updated_at >= CLAIM_TIMEOUT.ago

        taken = SocialPost.where(id: post.id, external_post_id: post.external_post_id, posted_at: nil)
          .where("updated_at < ?", CLAIM_TIMEOUT.ago)
          .update_all(external_post_id: token, updated_at: Time.current)
        if taken == 1
          { status: :claimed, record_id: post.id, token: token, creation_id: nil, fallback: false }
        else
          { status: :in_progress }
        end
      end

      def lock_existing_container(post, token_info)
        return nil if token_info[:state] == :leased_container && post.updated_at >= CLAIM_TIMEOUT.ago

        cid = token_info[:creation_id]
        fallback = token_info[:fallback] == true
        new_token = leased_container_token(cid, fallback: fallback)
        scope = SocialPost.where(id: post.id, external_post_id: post.external_post_id, posted_at: nil)
        scope = scope.where("updated_at < ?", CLAIM_TIMEOUT.ago) if token_info[:state] == :leased_container

        taken = scope.update_all(external_post_id: new_token, updated_at: Time.current)
        return nil unless taken == 1

        { status: :resume_container, record_id: post.id, token: new_token, creation_id: cid, fallback: fallback }
      end

      def record_container_id(claim, creation_id)
        new_token = leased_container_token(creation_id, fallback: claim[:fallback])
        updated = SocialPost.where(id: claim[:record_id], external_post_id: claim[:token], posted_at: nil)
          .update_all(external_post_id: new_token, updated_at: Time.current)
        raise "Social post lease was lost" unless updated == 1

        claim[:token] = new_token
        claim[:creation_id] = creation_id
      end

      def park_container_for_retry(claim)
        return if claim[:creation_id].blank?

        parked_token = pending_container_token(claim[:creation_id], fallback: claim[:fallback])
        SocialPost.where(id: claim[:record_id], external_post_id: claim[:token], posted_at: nil)
          .update_all(external_post_id: parked_token, updated_at: Time.current)
        claim[:token] = parked_token
      end

      def reset_claim_for_fallback(claim)
        new_token = "#{CLAIM_PREFIX}#{SecureRandom.uuid}"
        updated = SocialPost.where(id: claim[:record_id], external_post_id: claim[:token], posted_at: nil)
          .update_all(external_post_id: new_token, updated_at: Time.current)
        raise "Social post lease was lost" unless updated == 1

        claim[:token] = new_token
        claim[:creation_id] = nil
        claim[:fallback] = true
      end

      def release_social_post(claim)
        SocialPost.where(id: claim[:record_id], external_post_id: claim[:token], posted_at: nil).delete_all
      end

      def complete_social_post(claim, post_id)
        now = Time.current
        stored_id = stored_published_id(post_id, fallback: claim[:fallback])
        SocialPost.where(id: claim[:record_id], external_post_id: claim[:token], posted_at: nil)
          .update_all(external_post_id: stored_id, posted_at: now, updated_at: now)
      end

      def leased_container_token(creation_id, fallback:)
        prefix = fallback ? CONTAINER_FALLBACK_PREFIX : CONTAINER_PREFIX
        "#{prefix}#{creation_id}:#{SecureRandom.uuid}"
      end

      def pending_container_token(creation_id, fallback:)
        prefix = fallback ? PENDING_FALLBACK_PREFIX : PENDING_PREFIX
        "#{prefix}#{creation_id}"
      end

      def stored_published_id(post_id, fallback:)
        clean = display_post_id(post_id)
        fallback ? "#{FALLBACK_POST_PREFIX}#{clean}" : clean
      end

      def fallback_published?(external_post_id)
        external_post_id.to_s.start_with?(FALLBACK_POST_PREFIX)
      end

      def display_post_id(external_post_id)
        external_post_id.to_s.delete_prefix(FALLBACK_POST_PREFIX)
      end

      def reply_already_published(external_post_id, play_request:)
        post_id = display_post_id(external_post_id)
        is_fallback = fallback_published?(external_post_id)

        if play_request
          key = is_fallback ? :threads_import_already_published_fallback : :threads_import_already_published
          reply(key, url: play_request_url_for(play_request), post_id: post_id)
        else
          key = is_fallback ? :threads_import_already_published_fallback_expired : :threads_import_already_published_expired
          reply(key, post_id: post_id)
        end
      end

      def parse_unpublished_token(raw)
        str = raw.to_s
        if str.start_with?(PENDING_FALLBACK_PREFIX)
          { state: :pending, creation_id: str.delete_prefix(PENDING_FALLBACK_PREFIX).presence, fallback: true }
        elsif str.start_with?(PENDING_PREFIX)
          { state: :pending, creation_id: str.delete_prefix(PENDING_PREFIX).presence, fallback: false }
        elsif str.start_with?(CONTAINER_FALLBACK_PREFIX)
          cid = str.delete_prefix(CONTAINER_FALLBACK_PREFIX).split(":", 2).first.presence
          { state: :leased_container, creation_id: cid, fallback: true }
        elsif str.start_with?(CONTAINER_PREFIX)
          cid = str.delete_prefix(CONTAINER_PREFIX).split(":", 2).first.presence
          { state: :leased_container, creation_id: cid, fallback: false }
        else
          { state: :leased_claim, creation_id: nil, fallback: false }
        end
      end

      def notify_new_city_if_needed(play_request)
        return unless play_request.published_at.present?
        return if play_request.known_city?

        Telegram::AdminNotifier.notify_new_city(play_request, base_url: Social.app_url)
      end

      def resolve_user
        User.find_by(telegram_chat_id: @chat_id) ||
          User.find_by(telegram_chat_id: @from_id) ||
          User.where(admin: true).order(:created_at).first
      end

      def extract_image_file_id
        photos = @message["photo"]
        if photos.is_a?(Array) && photos.any?
          best = photos.max_by { |item| item["file_size"].to_i }
          return best["file_id"].to_s.presence if best.is_a?(Hash)
        end

        document = @message["document"]
        if document.is_a?(Hash) && Ai::ThreadsPostDraft::IMAGE_TYPES.include?(document["mime_type"])
          return document["file_id"].to_s.presence
        end

        nil
      end

      def incoming_text
        (@message["text"].presence || @message["caption"].presence).to_s.strip
      end

      def strip_urls(text)
        text.to_s.gsub(%r{https?://\S+}, "").squish
      end

      def cancel_command?(text)
        CANCEL_WORDS.include?(text.to_s.split.first.to_s.downcase.sub(/@\w+\z/, ""))
      end

      def non_private_chat?
        chat_type = @message.dig("chat", "type").to_s
        chat_type.present? && chat_type != "private"
      end

      def parse_date(value)
        return value if value.is_a?(Date)
        return nil if value.blank?

        Date.iso8601(value.to_s)
      rescue Date::Error
        nil
      end

      def parse_time(value)
        return value if value.is_a?(Time)
        return nil if value.blank?

        str = value.to_s.strip
        return nil unless str.match?(/\A\d{1,2}:\d{2}(?::\d{2})?\z/)

        Time.zone.parse(str)
      rescue ArgumentError
        nil
      end

      def read_state
        Rails.cache.read(self.class.cache_key(@chat_id))
      end

      def write_state(payload)
        Rails.cache.write(self.class.cache_key(@chat_id), payload, expires_in: SESSION_TTL)
      end

      def clear_state
        Rails.cache.delete(self.class.cache_key(@chat_id))
      end

      def locale
        @locale ||= Telegram::Helpers::UserLookup.locale_for(@chat_id)
      end

      def formatted_tag_line(tag)
        return "" if tag.blank?

        "\n#{Telegram::I18n.t(:threads_import_tag_line, locale: locale, tag: tag)}"
      end

      def threads_author_username(source_url)
        uri = URI.parse(source_url.to_s)
        match = uri.path.to_s.match(Social::ThreadsPostFetcher::PERMALINK_PATTERN)
        match ? match[1] : nil
      rescue URI::InvalidURIError
        nil
      end

      def follow_buttons_for(source_url)
        username = threads_author_username(source_url)
        return nil if username.blank?

        url = "https://www.threads.net/intent/follow?#{URI.encode_www_form(username: username)}"
        label = Telegram::I18n.t(:threads_import_follow_button, locale: locale, username: username)
        [ [ { text: label, url: url } ] ]
      end

      def reply(key, buttons: nil, **args)
        text = Telegram::I18n.t(key, locale: locale, **args)
        if buttons.present?
          Telegram::Api.send_with_buttons(@chat_id, text, buttons, parse_mode: nil)
        else
          Telegram::Api.send_simple(@chat_id, text, parse_mode: nil)
        end
      end
    end
  end
end
