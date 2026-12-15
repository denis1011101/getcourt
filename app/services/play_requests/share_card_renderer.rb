# frozen_string_literal: true

require "cgi"

module PlayRequests
  # Renders a PNG share card for a PlayRequest (used for Threads quote posts).
  # Mirrors the dark card visual language of Games::ShareCardRenderer.
  class ShareCardRenderer
    CANVAS_WIDTH  = 640
    CARD_MARGIN   = 20
    CARD_PADDING  = 22
    CARD_WIDTH    = CANVAS_WIDTH - CARD_MARGIN * 2
    CONTENT_WIDTH = CARD_WIDTH - CARD_PADDING * 2
    ACCENT_HEIGHT = 4
    BRAND_HEIGHT  = 26
    RENDER_DPI    = 144

    FONT_FAMILY  = "DejaVu Sans, Arial, sans-serif"
    MEASURE_FONT = "DejaVu Sans"

    PAGE_BG     = "#0F172A"
    CARD_BG     = "#1E293B"
    CARD_BORDER = "#FFFFFF"
    TITLE_COLOR = "#F1F5F9"
    BODY_COLOR  = "#CBD5E1"
    MUTED_COLOR = "#94A3B8"
    KIND_BG     = "#6366F1"
    KIND_COLOR  = "#C7D2FE"
    BRAND_COLOR = "#475569"

    SPORT_ACCENTS = {
      "tennis" => "#22C55E",
      "padel" => "#3B82F6",
      "table_tennis" => "#F97316",
      "squash" => "#A855F7"
    }.freeze
    DEFAULT_ACCENT = "#6366F1"

    BADGE_STYLES = {
      sport: { fill: "#334155", fill_opacity: 1, color: "#F1F5F9" },
      skill: { fill: "#F59E0B", fill_opacity: 0.15, color: "#FDE68A" }
    }.freeze

    BADGE_HEIGHT  = 24
    BADGE_FONT    = 13
    BADGE_PADDING = 10
    BADGE_GAP     = 6

    class << self
      def render_data(play_request, locale: I18n.locale)
        Images::SvgRasterizer.render_png(svg_markup(play_request, locale: locale), dpi: RENDER_DPI)
      end

      def svg_markup(play_request, locale: I18n.locale)
        I18n.with_locale(locale) { build_svg(play_request) }
      end

      private

      def build_svg(play_request)
        Thread.current[:play_request_card_text_widths] = {}
        body = []
        x = CARD_MARGIN + CARD_PADDING
        y = CARD_MARGIN + ACCENT_HEIGHT + CARD_PADDING

        y = draw_kind_pill(body, play_request, x, y)
        y = draw_location(body, play_request, x, y)
        y = draw_badges(body, play_request, x, y)
        y = draw_schedule(body, play_request, x, y)
        y = draw_description(body, play_request, x, y)

        card_height = y + CARD_PADDING - CARD_MARGIN
        height = CARD_MARGIN * 2 + card_height + BRAND_HEIGHT

        <<~SVG
          <svg width="#{CANVAS_WIDTH}" height="#{height}" viewBox="0 0 #{CANVAS_WIDTH} #{height}" xmlns="http://www.w3.org/2000/svg">
            <defs>
              <clipPath id="card">
                <rect x="#{CARD_MARGIN}" y="#{CARD_MARGIN}" width="#{CARD_WIDTH}" height="#{card_height}" rx="12"/>
              </clipPath>
            </defs>
            <rect width="#{CANVAS_WIDTH}" height="#{height}" fill="#{PAGE_BG}"/>
            <rect x="#{CARD_MARGIN}" y="#{CARD_MARGIN}" width="#{CARD_WIDTH}" height="#{card_height}" rx="12" fill="#{CARD_BG}" stroke="#{CARD_BORDER}" stroke-opacity="0.1"/>
            <rect x="#{CARD_MARGIN}" y="#{CARD_MARGIN}" width="#{CARD_WIDTH}" height="#{ACCENT_HEIGHT}" fill="#{accent_color(play_request)}" clip-path="url(#card)"/>
            #{body.join("\n  ")}
            <text x="#{CANVAS_WIDTH / 2}" y="#{height - 10}" fill="#{BRAND_COLOR}" font-size="12" font-family="#{FONT_FAMILY}" text-anchor="middle">getcourt.co</text>
          </svg>
        SVG
      ensure
        Thread.current[:play_request_card_text_widths] = nil
      end

      def draw_kind_pill(body, play_request, x, y)
        label = I18n.t("play_requests.kinds.#{play_request.kind}", default: play_request.kind.to_s.humanize)
        width = [ text_width(label, size: 13, weight: 600) + 20, CONTENT_WIDTH ].min
        body << rounded_rect(x, y, width, 26, 6, KIND_BG, 0.2)
        body << text(x + 10, y + 17, label, size: 13, weight: 600, color: KIND_COLOR)
        y + 38
      end

      def draw_location(body, play_request, x, y)
        city_record = play_request.city_record
        country = LocationFilters::COUNTRY_NAMES[city_record&.country_code]
        headline = [ play_request.city, country ].compact_blank.join(", ")
        lines = wrap_text(headline, CONTENT_WIDTH, size: 22, weight: 700, max_lines: 2)
        lines.each_with_index do |line, index|
          body << text(x, y + 22 + index * 28, line, size: 22, weight: 700, color: TITLE_COLOR)
        end
        y + lines.size * 28 + 10
      end

      def draw_badges(body, play_request, x, y)
        badges = badges_for(play_request)
        return y if badges.empty?

        cx = x
        cy = y
        badges.each do |badge|
          width = badge_width(badge)
          if cx > x && cx + width > x + CONTENT_WIDTH
            cx = x
            cy += BADGE_HEIGHT + BADGE_GAP
          end
          draw_badge(body, badge, cx, cy)
          cx += width + BADGE_GAP
        end

        cy + BADGE_HEIGHT + 14
      end

      def draw_schedule(body, play_request, x, y)
        parts = []
        parts << I18n.l(play_request.proposed_date, format: :short) if play_request.proposed_date.present?
        parts << play_request.proposed_time.strftime("%H:%M") if play_request.proposed_time.present?
        parts << play_request.court_name if play_request.court_name.present?
        return y if parts.empty?

        line = truncate_to(parts.join(" · "), CONTENT_WIDTH, size: 13, weight: 500)
        body << text(x, y + 14, line, size: 13, weight: 500, color: MUTED_COLOR)
        y + 26
      end

      def draw_description(body, play_request, x, y)
        description = play_request.description.to_s.squish
        return y if description.blank?

        lines = wrap_text(description, CONTENT_WIDTH, size: 15, weight: 400, max_lines: 5)
        lines.each_with_index do |line, index|
          body << text(x, y + 16 + index * 22, line, size: 15, weight: 400, color: BODY_COLOR)
        end
        y + lines.size * 22 + 6
      end

      def badges_for(play_request)
        badges = []
        if play_request.sport.present?
          sport_key = play_request.sport.to_s.parameterize(separator: "_")
          badges << { style: :sport, text: I18n.t("games.sports.#{sport_key}", default: play_request.sport.to_s) }
        end
        if play_request.skill_level.present?
          badges << { style: :skill, text: User.skill_level_label(play_request.skill_level) }
        end
        badges
      end

      def accent_color(play_request)
        SPORT_ACCENTS[play_request.sport.to_s.parameterize(separator: "_")] || DEFAULT_ACCENT
      end

      def draw_badge(body, badge, x, y)
        style = BADGE_STYLES.fetch(badge[:style])
        body << rounded_rect(x, y, badge_width(badge), BADGE_HEIGHT, BADGE_HEIGHT / 2, style[:fill], style[:fill_opacity])
        body << text(x + BADGE_PADDING, y + 16, badge[:text], size: BADGE_FONT, weight: 500, color: style[:color])
      end

      def badge_width(badge)
        text_width(badge[:text], size: BADGE_FONT, weight: 500) + BADGE_PADDING * 2
      end

      def rounded_rect(x, y, width, height, radius, fill, opacity = 1)
        %(<rect x="#{x}" y="#{y}" width="#{width}" height="#{height}" rx="#{radius}" fill="#{fill}" fill-opacity="#{opacity}"/>)
      end

      def text(x, y, value, size:, weight: 400, color: TITLE_COLOR, anchor: nil)
        anchor_attr = anchor ? %( text-anchor="#{anchor}") : ""
        %(<text x="#{x}" y="#{y}" fill="#{color}" font-size="#{size}" font-weight="#{weight}" font-family="#{FONT_FAMILY}"#{anchor_attr}>#{CGI.escapeHTML(value.to_s)}</text>)
      end

      def wrap_text(value, max_width, size:, weight: 400, max_lines: 3)
        words = value.to_s.split(/\s+/).reject(&:blank?)
        return [] if words.empty?

        lines = []
        current = nil
        leftover = false

        words.each do |word|
          candidate = current ? "#{current} #{word}" : word
          if current.nil? || text_width(candidate, size: size, weight: weight) <= max_width
            current = candidate
            next
          end

          lines << current
          if lines.size >= max_lines
            current = nil
            leftover = true
            break
          end
          current = word
        end

        lines << current if current && lines.size < max_lines
        lines[-1] = "#{lines.last}…" if leftover && lines.any?
        lines.map { |line| truncate_to(line, max_width, size: size, weight: weight) }
      end

      def truncate_to(value, max_width, size:, weight: 400)
        value = value.to_s
        return value if text_width(value, size: size, weight: weight) <= max_width

        low = 0
        high = value.length - 1
        while low < high
          mid = (low + high + 1) / 2
          if text_width("#{value[0, mid]}…", size: size, weight: weight) <= max_width
            low = mid
          else
            high = mid - 1
          end
        end

        "#{value[0, low]}…"
      end

      def text_width(value, size:, weight: 400)
        return 0 if value.to_s.empty?

        key = [ value, size, weight ]
        cache = (Thread.current[:play_request_card_text_widths] ||= {})
        cache[key] ||= begin
          require "vips" unless defined?(Vips::Image)
          font = weight.to_i >= 600 ? "#{MEASURE_FONT} Bold #{size}" : "#{MEASURE_FONT} #{size}"
          Vips::Image.text(value.to_s, font: font, dpi: 72).width
        rescue StandardError => e
          Rails.logger.warn("[PlayRequestShareCard] text measure failed: #{e.class} #{e.message}")
          (value.to_s.length * size * 0.55).round
        end
      end
    end
  end
end
