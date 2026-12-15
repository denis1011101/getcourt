# frozen_string_literal: true

module Social
  module Content
    # Quote post on Threads for a PlayRequest created from a shared Threads post.
    # Topic tag is strictly the English city name (no sport, no skill level).
    # Skill level appears in text only when specified on the PlayRequest.
    class PlayRequestQuote < Base
      attr_reader :play_request, :quote_post_id

      def initialize(play_request, quote_post_id:)
        @play_request = play_request
        @quote_post_id = quote_post_id.to_s.strip.presence
      end

      def kind
        "play_request_quote"
      end

      def dedup_key
        "source:#{PlayRequest.source_from(@play_request.source_url) || @play_request.id}"
      end

      def available?
        @play_request.persisted? && @play_request.open? && @quote_post_id.present?
      end

      def image_url
        Rails.application.routes.url_helpers.play_request_share_card_url(
          @play_request,
          host: Social.app_host,
          protocol: "https"
        )
      end

      def topic_tag
        ThreadsPostingService.sanitize_topic_tag(english_city_name)
      end

      def play_request_url
        Rails.application.routes.url_helpers.play_request_url(
          @play_request,
          host: Social.app_host,
          protocol: "https"
        )
      end

      def text(locale:, limit: nil)
        I18n.with_locale(locale) do
          header = [
            I18n.t("social.play_request_quote.kinds.#{@play_request.kind}", default: @play_request.kind.to_s.humanize),
            [ english_city_name, @play_request.sport.presence, skill_level_label ].compact.join(" · "),
            schedule_line
          ].compact_blank.join("\n")
          url = play_request_url
          description = @play_request.description.to_s.squish

          if limit
            fixed = [ header, url ].compact_blank.join("\n\n")
            budget = limit - RichText.grapheme_length(fixed) - 2
            description = budget.positive? ? RichText.truncate(description, budget) : ""
          end

          result = [ header, description, url ].reject(&:blank?).join("\n\n")
          RichText.truncate(result, limit)
        end
      end

      private

      def body(locale:)
        text(locale: locale)
      end

      def skill_level_label
        return nil if @play_request.skill_level.blank?

        User.skill_level_label(@play_request.skill_level)
      end

      def schedule_line
        parts = []
        parts << I18n.l(@play_request.proposed_date, format: :short) if @play_request.proposed_date.present?
        parts << @play_request.proposed_time.strftime("%H:%M") if @play_request.proposed_time.present?
        parts << @play_request.court_name if @play_request.court_name.present?
        return nil if parts.empty?

        parts.join(" · ")
      end

      def english_city_name
        @english_city_name ||= begin
          city = @play_request.city_record
          raw = city&.asciiname.presence ||
                city&.canonical_name.presence ||
                PlayRequest.location_override_for(@play_request.city)&.first ||
                @play_request.city.to_s

          transliterated = I18n.transliterate(raw.to_s, locale: :ru)
          ascii = I18n.transliterate(transliterated, locale: :en)
          result = ascii.include?("?") ? raw.to_s : ascii
          result.squish
        end
      end
    end
  end
end
