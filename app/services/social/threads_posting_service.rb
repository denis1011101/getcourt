require "net/http"
require "json"

module Social
  # Meta Graph API в два шага: контейнер -> ожидание готовности -> публикация.
  # Кода это не меняет: токен из дев-программы Meta из РФ пока не получить,
  # поэтому адаптер просто молчит, пока в окружении нет ключей.
  class ThreadsPostingService
    HOST = "https://graph.threads.net".freeze
    VERSION = "v1.0".freeze
    TEXT_LIMIT = 500
    TOPIC_TAG_LIMIT = 50
    OPEN_TIMEOUT = 10
    READ_TIMEOUT = 20
    CONTAINER_POLL_INTERVALS = [ 1, 2, 3, 5, 5 ].freeze
    TERMINAL_CONTAINER_STATUSES = %w[ERROR EXPIRED].freeze
    READY_CONTAINER_STATUSES = %w[FINISHED PUBLISHED].freeze

    Result = Struct.new(:post_id, :creation_id, :status, :retryable_new_container, :quote_rejected, :error, keyword_init: true) do
      def published?
        post_id.present?
      end

      def uncertain?
        !published? && !retryable_new_container
      end

      def quote_rejected?
        quote_rejected == true
      end
    end

    def self.configured?
      ENV["THREADS_ACCESS_TOKEN"].to_s.strip.present? &&
        ENV["THREADS_USER_ID"].to_s.strip.present?
    end

    def self.sanitize_topic_tag(value)
      value.to_s.delete_prefix("#").gsub(/[.&]/, "").squish.first(TOPIC_TAG_LIMIT).presence
    end

    def initialize(content:, locale: :en, creation_id: nil, on_container_created: nil, poll_intervals: CONTAINER_POLL_INTERVALS, sleeper: Kernel.method(:sleep))
      @content = content
      @locale = locale
      @existing_creation_id = creation_id.to_s.strip.presence
      @on_container_created = on_container_created
      @poll_intervals = poll_intervals
      @sleeper = sleeper
    end

    def call
      call_with_result.post_id
    end

    def call_with_result
      return Result.new(status: :not_configured, retryable_new_container: true, quote_rejected: false) unless self.class.configured?

      creation_id = @existing_creation_id
      if creation_id.present?
        status = wait_for_container(creation_id)
        return terminal_container_result(creation_id, status) if TERMINAL_CONTAINER_STATUSES.include?(status)
        return Result.new(creation_id: creation_id, status: :in_progress, retryable_new_container: false, quote_rejected: false) unless READY_CONTAINER_STATUSES.include?(status)
      else
        create_result = create_container
        unless create_result[:id].present?
          return Result.new(
            status: :create_failed,
            retryable_new_container: true,
            quote_rejected: create_result[:quote_rejected] == true,
            error: create_result[:error]
          )
        end

        creation_id = create_result[:id]
        @on_container_created&.call(creation_id)

        if wait_for_processing?
          status = wait_for_container(creation_id)
          return terminal_container_result(creation_id, status) if TERMINAL_CONTAINER_STATUSES.include?(status)
          return Result.new(creation_id: creation_id, status: :in_progress, retryable_new_container: false, quote_rejected: false) unless READY_CONTAINER_STATUSES.include?(status)
        end
      end

      publish_result = publish(creation_id)
      return Result.new(post_id: publish_result[:id], creation_id: creation_id, status: :published, retryable_new_container: false, quote_rejected: false) if publish_result[:id].present?

      if publish_result[:definite_failure]
        status = fetch_container_status(creation_id)
        return terminal_container_result(creation_id, status) if TERMINAL_CONTAINER_STATUSES.include?(status)
      end

      # Uncertain outcome (timeout / network error / 5xx after publish attempt):
      # keep creation_id so retries reuse it idempotently instead of creating a duplicate post.
      Result.new(creation_id: creation_id, status: :uncertain, retryable_new_container: false, quote_rejected: false, error: publish_result[:error])
    end

    # Inspects an already-created container status without creating a new container.
    def container_status(creation_id)
      return nil unless self.class.configured? && creation_id.present?

      fetch_container_status(creation_id)
    end

    private

    def text
      @text ||= @content.text(locale: @locale, limit: TEXT_LIMIT)
    end

    def create_container
      params = { text: text, access_token: ENV["THREADS_ACCESS_TOKEN"] }
      if @content.image_url.present?
        params[:media_type] = "IMAGE"
        params[:image_url] = @content.image_url
      else
        params[:media_type] = "TEXT"
        if @content.respond_to?(:link_attachment) && @content.link_attachment.present?
          params[:link_attachment] = @content.link_attachment.to_s
        end
      end
      if @content.respond_to?(:quote_post_id) && @content.quote_post_id.present?
        params[:quote_post_id] = @content.quote_post_id.to_s
      end
      if @content.respond_to?(:topic_tag) && (tag = self.class.sanitize_topic_tag(@content.topic_tag)).present?
        params[:topic_tag] = tag
      end

      response = post_form(URI("#{HOST}/#{VERSION}/#{ENV['THREADS_USER_ID']}/threads"), params)
      if response.is_a?(Net::HTTPSuccess)
        id = JSON.parse(response.body)["id"].to_s.presence
        return { id: id, quote_rejected: false } if id

        return { id: nil, quote_rejected: false, error: "empty container id" }
      end

      Rails.logger.error("[Social] threads create_container HTTP #{response.code}: #{response.body.to_s.first(300)}")
      { id: nil, quote_rejected: response.code.to_i.between?(400, 499), error: "HTTP #{response.code}" }
    rescue => e
      Rails.logger.error("[Social] threads create_container failed: #{e.class} #{e.message}")
      { id: nil, quote_rejected: false, error: "#{e.class}: #{e.message}" }
    end

    def wait_for_processing?
      @content.image_url.present? || (@content.respond_to?(:link_attachment) && @content.link_attachment.present?)
    end

    def wait_for_container(creation_id)
      status = fetch_container_status(creation_id)
      return status if READY_CONTAINER_STATUSES.include?(status) || TERMINAL_CONTAINER_STATUSES.include?(status)

      @poll_intervals.each do |delay|
        @sleeper.call(delay) if delay.to_f.positive?
        status = fetch_container_status(creation_id)
        return status if READY_CONTAINER_STATUSES.include?(status) || TERMINAL_CONTAINER_STATUSES.include?(status)
      end

      status
    end

    def fetch_container_status(creation_id)
      uri = URI("#{HOST}/#{VERSION}/#{creation_id}")
      uri.query = URI.encode_www_form(fields: "status,error_message", access_token: ENV["THREADS_ACCESS_TOKEN"])
      response = http_get(uri)
      unless response.is_a?(Net::HTTPSuccess)
        Rails.logger.warn("[Social] threads status check HTTP #{response.code} for container #{creation_id}")
        return nil
      end

      payload = JSON.parse(response.body)
      status = payload["status"].to_s.upcase.presence
      if TERMINAL_CONTAINER_STATUSES.include?(status)
        Rails.logger.error("[Social] threads container #{creation_id} #{status}: #{payload['error_message']}")
      end
      status
    rescue => e
      Rails.logger.warn("[Social] threads status check failed for container #{creation_id}: #{e.class} #{e.message}")
      nil
    end

    def publish(creation_id)
      response = post_form(
        URI("#{HOST}/#{VERSION}/#{ENV['THREADS_USER_ID']}/threads_publish"),
        creation_id: creation_id,
        access_token: ENV["THREADS_ACCESS_TOKEN"]
      )
      if response.is_a?(Net::HTTPSuccess)
        id = JSON.parse(response.body)["id"].to_s.presence
        return { id: id, definite_failure: false } if id

        return { id: nil, definite_failure: false, error: "empty publish id" }
      end

      Rails.logger.error("[Social] threads publish HTTP #{response.code}: #{response.body.to_s.first(300)}")
      { id: nil, definite_failure: response.code.to_i.between?(400, 499), error: "HTTP #{response.code}" }
    rescue => e
      Rails.logger.error("[Social] threads publish failed: #{e.class} #{e.message}")
      { id: nil, definite_failure: false, error: "#{e.class}: #{e.message}" }
    end

    def terminal_container_result(creation_id, status)
      Result.new(
        creation_id: creation_id,
        status: status.downcase.to_sym,
        retryable_new_container: true,
        quote_rejected: status == "ERROR",
        error: "container #{status}"
      )
    end

    def post_form(uri, params)
      http = Net::HTTP.new(uri.host, uri.port)
      http.use_ssl = uri.scheme == "https"
      http.open_timeout = OPEN_TIMEOUT
      http.read_timeout = READ_TIMEOUT
      request = Net::HTTP::Post.new(uri)
      request.set_form_data(params)
      http.request(request)
    end

    def http_get(uri)
      http = Net::HTTP.new(uri.host, uri.port)
      http.use_ssl = uri.scheme == "https"
      http.open_timeout = OPEN_TIMEOUT
      http.read_timeout = READ_TIMEOUT
      http.request(Net::HTTP::Get.new(uri))
    end
  end
end
