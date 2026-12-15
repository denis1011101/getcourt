# frozen_string_literal: true

require "net/http"
require "json"
require "uri"

module Social
  # Fetches a public Threads post's numeric ID (needed for quote_post_id) and text
  # via Meta's Threads Profile Discovery API (`GET /v1.0/profile_posts`).
  class ThreadsPostFetcher
    HOST = "https://graph.threads.net"
    VERSION = "v1.0"
    PERMALINK_PATTERN = %r{\A/@([\w.]+)/post/([\w-]+)(?:/.*)?\z}i
    SHORTCODE_PATTERN = %r{\A/(?:@[\w.]+/post|t)/([\w-]+)(?:/.*)?\z}i
    ALLOWED_REDIRECT_HOSTS = %w[threads.com www.threads.com threads.net www.threads.net].freeze
    MAX_REDIRECTS = 3
    MAX_PAGES = 3
    PAGE_LIMIT = 50
    OPEN_TIMEOUT = 5
    READ_TIMEOUT = 8

    Result = Struct.new(:id, :text, :source_url, :error, keyword_init: true) do
      def fetched?
        id.present? && text.present?
      end

      def quotable?
        id.present?
      end
    end

    def self.call(url)
      new(url).call
    end

    def initialize(url)
      @raw_url = url.to_s
    end

    def call
      source_url = PlayRequest.source_from(@raw_url)
      return Result.new(error: :invalid_url) if source_url.blank?

      token = ENV["THREADS_ACCESS_TOKEN"].to_s.strip
      return Result.new(source_url: source_url, error: :not_configured) if token.blank?

      resolved_url = resolve_url(source_url)
      username, shortcode = extract_username_and_shortcode(resolved_url)
      return Result.new(source_url: resolved_url, error: :unresolvable_url) if username.blank? || shortcode.blank?

      post = find_post_in_profile(username: username, shortcode: shortcode, token: token)
      return Result.new(source_url: resolved_url, error: :api_unavailable) if post == :api_error
      return Result.new(source_url: resolved_url, error: :not_found) unless post

      text = post["text"].to_s.strip.presence
      permalink = PlayRequest.source_from(post["permalink"]) || resolved_url
      Result.new(
        id: post["id"].to_s.presence,
        text: text,
        source_url: permalink,
        error: text.nil? ? :empty_text : nil
      )
    rescue StandardError => e
      Rails.logger.warn("[Social::ThreadsPostFetcher] failed: #{e.class} #{e.message}")
      Result.new(source_url: source_url, error: :api_unavailable)
    end

    private

    def resolve_url(url)
      return url if extract_username_and_shortcode(url).all?(&:present?)

      current = url
      MAX_REDIRECTS.times do
        uri = URI.parse(current)
        break unless ALLOWED_REDIRECT_HOSTS.include?(uri.host&.downcase)

        response = http_get(uri, method: :head)
        break unless response.is_a?(Net::HTTPRedirection) && response["location"].present?

        next_uri = URI.join(uri, response["location"])
        break unless ALLOWED_REDIRECT_HOSTS.include?(next_uri.host&.downcase)

        canonical = PlayRequest.source_from(next_uri.to_s)
        break if canonical.blank?

        current = canonical
        break if extract_username_and_shortcode(current).all?(&:present?)
      end
      current
    rescue URI::InvalidURIError, StandardError => e
      Rails.logger.debug("[Social::ThreadsPostFetcher] redirect resolve skipped: #{e.class} #{e.message}")
      url
    end

    def find_post_in_profile(username:, shortcode:, token:)
      cursor = nil
      MAX_PAGES.times do
        params = {
          username: username,
          fields: "id,text,permalink",
          limit: PAGE_LIMIT,
          access_token: token
        }
        params[:after] = cursor if cursor.present?

        uri = URI("#{HOST}/#{VERSION}/profile_posts")
        uri.query = URI.encode_www_form(params)

        response = http_get(uri)
        unless response.is_a?(Net::HTTPSuccess)
          Rails.logger.warn("[Social::ThreadsPostFetcher] profile_posts HTTP #{response.code} for @#{username}")
          return :api_error
        end

        payload = JSON.parse(response.body)
        posts = Array(payload["data"])
        matched = posts.find { |item| shortcode_from(item["permalink"]) == shortcode }
        return matched if matched

        cursor = payload.dig("paging", "cursors", "after").to_s.presence
        break if cursor.blank?
      end
      nil
    rescue JSON::ParserError, StandardError => e
      Rails.logger.warn("[Social::ThreadsPostFetcher] profile_posts error: #{e.class} #{e.message}")
      :api_error
    end

    def extract_username_and_shortcode(url)
      uri = URI.parse(url.to_s)
      match = uri.path.to_s.match(PERMALINK_PATTERN)
      match ? [ match[1], match[2] ] : [ nil, nil ]
    rescue URI::InvalidURIError
      [ nil, nil ]
    end

    def shortcode_from(url)
      return nil if url.blank?

      uri = URI.parse(url.to_s)
      uri.path.to_s[SHORTCODE_PATTERN, 1]
    rescue URI::InvalidURIError
      nil
    end

    def http_get(uri, method: :get)
      Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == "https", open_timeout: OPEN_TIMEOUT, read_timeout: READ_TIMEOUT) do |http|
        request = method == :head ? Net::HTTP::Head.new(uri) : Net::HTTP::Get.new(uri)
        http.request(request)
      end
    end
  end
end
