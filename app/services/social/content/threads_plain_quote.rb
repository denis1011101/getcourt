# frozen_string_literal: true

module Social
  module Content
    # Plain AI-written Threads quote post without creating a GetCourt PlayRequest.
    # Supports 2 modes:
    # - :quote_id   -> TEXT + quote_post_id
    # - :quote_link -> TEXT + link_attachment (Threads quotes the URL)
    # Topic tag prefers the English city name when available, otherwise sport, otherwise none.
    class ThreadsPlainQuote < Base
      MODES = %i[quote_id quote_link].freeze

      attr_reader :mode

      def initialize(source_url:, description:, quote_post_id: nil, city: nil, sport: nil, mode: nil)
        @source_url = PlayRequest.source_from(source_url)
        @description = description.to_s.squish
        @raw_quote_post_id = quote_post_id.to_s.strip.presence
        @city = city.to_s.squish.presence
        @sport = sport.to_s.squish.presence
        @mode = (mode&.to_sym || (@raw_quote_post_id.present? ? :quote_id : :quote_link))
        raise ArgumentError, "Unknown mode: #{@mode.inspect}" unless MODES.include?(@mode)
      end

      def kind
        "threads_plain_quote"
      end

      def dedup_key
        "source:#{source_url}"
      end

      def available?
        return false if @description.blank?

        case @mode
        when :quote_id then quote_post_id.present?
        when :quote_link then link_attachment.present?
        end
      end

      def quote_post_id
        @raw_quote_post_id if @mode == :quote_id
      end

      def link_attachment
        source_url if @mode == :quote_link
      end

      def image_url
        nil
      end

      def source_url
        @source_url
      end

      def topic_tag
        raw = english_city_name.presence || @sport
        ThreadsPostingService.sanitize_topic_tag(raw)
      end

      def text(locale:, limit: nil)
        RichText.truncate(@description, limit)
      end

      private

      def body(locale:)
        @description
      end

      def english_city_name
        return nil if @city.blank?

        @english_city_name ||= begin
          city_record = PlayRequest.catalog_city_for(@city)
          raw = city_record&.asciiname.presence ||
                city_record&.canonical_name.presence ||
                PlayRequest.location_override_for(@city)&.first ||
                @city

          transliterated = I18n.transliterate(raw.to_s, locale: :ru)
          ascii = I18n.transliterate(transliterated, locale: :en)
          result = ascii.include?("?") ? raw.to_s : ascii
          result.squish.presence
        end
      end
    end
  end
end
