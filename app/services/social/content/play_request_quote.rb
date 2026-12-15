# frozen_string_literal: true

module Social
  module Content
    # Threads post for a PlayRequest created from a shared Threads post.
    # Supports 3 modes:
    # - :quote_id      -> IMAGE (share card PNG) + quote_post_id + GetCourt link
    # - :quote_link    -> TEXT + link_attachment (Threads quotes the URL) + GetCourt link
    # - :fallback_card -> IMAGE (share card PNG) + GetCourt link + original post link
    # Topic tag is always strictly the English city name (no sport, no skill level).
    # Skill level appears in text only when specified on the PlayRequest.
    class PlayRequestQuote < Base
      MODES = %i[quote_id quote_link fallback_card].freeze

      attr_reader :play_request, :mode

      def initialize(play_request, quote_post_id: nil, mode: nil)
        @play_request = play_request
        @raw_quote_post_id = quote_post_id.to_s.strip.presence
        @mode = (mode&.to_sym || (@raw_quote_post_id.present? ? :quote_id : :quote_link))
        raise ArgumentError, "Unknown mode: #{@mode.inspect}" unless MODES.include?(@mode)
      end

      def kind
        "play_request_quote"
      end

      def dedup_key
        "source:#{source_url || @play_request.id}"
      end

      def available?
        return false unless @play_request.persisted? && @play_request.open?

        case @mode
        when :quote_id then quote_post_id.present?
        when :quote_link then link_attachment.present?
        when :fallback_card then true
        end
      end

      def quote_post_id
        @raw_quote_post_id if @mode == :quote_id
      end

      def link_attachment
        source_url if @mode == :quote_link
      end

      def image_url
        return nil if @mode == :quote_link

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

      def source_url
        PlayRequest.source_from(@play_request.source_url)
      end

      def text(locale:, limit: nil)
        I18n.with_locale(locale) do
          header = [
            I18n.t("social.play_request_quote.kinds.#{@play_request.kind}", default: @play_request.kind.to_s.humanize),
            [ english_city_name, @play_request.sport.presence, skill_level_label ].compact.join(" · "),
            schedule_line
          ].compact_blank.join("\n")
          footer = footer_links
          description = @play_request.description.to_s.squish

          if limit
            fixed = [ header, footer ].compact_blank.join("\n\n")
            budget = limit - RichText.grapheme_length(fixed) - 2
            description = budget.positive? ? RichText.truncate(description, budget) : ""
          end

          result = [ header, description, footer ].reject(&:blank?).join("\n\n")
          RichText.truncate(result, limit)
        end
      end

      private

      def body(locale:)
        text(locale: locale)
      end

      def footer_links
        links = [ play_request_url ]
        links << source_url if @mode == :fallback_card && source_url.present?
        links.join("\n")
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
