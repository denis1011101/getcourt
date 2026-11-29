class AiChatController < ApplicationController
  skip_before_action :authenticate_user!

  def chat
    return render_sign_in_required unless current_user

    message = params[:message].to_s.strip
    source_url = PlayRequest.source_from(message)
    if source_url || params[:import_post] == "1"
      source_url ||= PlayRequest.source_from(params[:draft_source_url])
      return draft_from_post(message, source_url)
    end

    screenshot = params[:screenshot].presence
    return render json: { error: "Message is required" }, status: :unprocessable_entity if message.blank? && screenshot.nil?
    if screenshot && !Ai::ThreadsPostDraft.accepts?(screenshot)
      return render json: { error: t("play_requests.invalid_screenshot") }, status: :unprocessable_entity
    end

    locale = I18n.locale.to_s
    service = Ai::AssistantService.new(current_user)
    history = Ai::ChatContextStore.fetch(channel: :web, key: request.session.id)

    begin
      reply = service.chat(message.presence || "See the attached screenshot.", locale: locale, history: history, screenshot: screenshot)
      Ai::ChatContextStore.append(channel: :web, key: request.session.id, user_message: [ message, ("[screenshot attached]" if screenshot) ].compact_blank.join("\n"), assistant_message: reply)
      render json: {
        reply: reply,
        reply_html: helpers.link_telegram_usernames(reply, link_class: "text-indigo-600 dark:text-indigo-300 hover:underline")
      }
    rescue => e
      Rails.logger.error("[AiChatController] #{e.class}: #{e.message}")
      render json: { error: "Sorry, something went wrong. Try again." }, status: :unprocessable_entity
    end
  end

  private

  def render_sign_in_required
    text = t("games.ai_chat.sign_in_required")
    render json: { reply: text, reply_html: helpers.link_to(text, new_session_path, class: "underline") }, status: :unauthorized
  end

  def draft_from_post(message, source_url)
    screenshot = params[:screenshot]
    if screenshot && !Ai::ThreadsPostDraft.accepts?(screenshot)
      return render json: { error: t("play_requests.invalid_screenshot") }, status: :unprocessable_entity
    end

    attributes = extract_post_attributes(message, screenshot)
    @play_request = PlayRequest.new(attributes.merge(source_url: source_url))
    render json: {
      reply: t(attributes.empty? ? "play_requests.draft_incomplete" : "play_requests.draft_ready"),
      source_url: source_url,
      needs_details: attributes.empty?,
      draft_html: render_to_string(template: "play_requests/draft", formats: [ :html ], layout: false)
    }
  end

  def extract_post_attributes(message, screenshot)
    Ai::ThreadsPostDraft.new.call(message: message, screenshot: screenshot)
  rescue RubyLLM::Error, RubyLLM::ConfigurationError, RubyLLM::ModelNotFoundError, Faraday::Error, Timeout::Error, JSON::ParserError => e
    Rails.logger.warn("[AiChatController] Threads draft extraction failed (#{e.class})")
    {}
  end
end
