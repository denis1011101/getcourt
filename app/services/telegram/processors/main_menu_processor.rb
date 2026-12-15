module Telegram
  module Processors
    class MainMenuProcessor
      class << self
        # Process only top-level main-menu updates (currently only /courts command)
        def process_update(update)
          if (msg = update["message"])
            handle_message(msg)
          end
        rescue => e
          Rails.logger.error "[Telegram::MainMenuProcessor] process_update error: #{e.class} #{e.message}"
        end

        def handle_message(message)
          Rails.logger.debug "[Telegram::MainMenuProcessor] incoming message: #{message.inspect}"

          # [bot-menu-off] Отключено намеренно: пользуемся сайтом getcourt.co,
          # бот оставлен только для приглашений и карточки игры.
          # Раскомментировать, если решим вернуть функциональность в бот.
          # begin
          #   return if Telegram::Flows::StatsScoreFlow.handle_message(message)
          # rescue => e
          #   Rails.logger.error "[Telegram::MainMenuProcessor] StatsScoreFlow error: #{e.class} #{e.message}"
          # end
          # begin
          #   return if Telegram::Flows::StatsFieldInputFlow.handle_message(message)
          # rescue => e
          #   Rails.logger.error "[Telegram::MainMenuProcessor] StatsFieldInputFlow error: #{e.class} #{e.message}"
          # end
          # chat = message["chat"] || {}
          # chat_id = (chat["id"] || message.dig("from", "id")).to_s
          # if Rails.cache.read("telegram:edit:chat:#{chat_id}")
          #   Telegram::Flows::Games::EditResponder.handle_message(message) rescue nil
          #   return
          # end
          # begin
          #   return if Telegram::Flows::Games::InviteFlow.handle_message(message)
          # rescue
          #   false
          # end
          # return if Telegram::Processors::ReplyProcessor.process(message)

          chat = message["chat"] || {}
          chat_id = (chat["id"] || message.dig("from", "id")).to_s
          text = message["text"].to_s.strip
          cmd = text.split.first.to_s.downcase

          case cmd
          when /\A\/start\b/
            chat_id = message.dig("chat", "id") || message.dig("from", "id")
            begin
              user = User.find_or_initialize_by(telegram_chat_id: chat_id.to_s)
              telegram_locale = Telegram::I18n.locale_from_language_code(message.dig("from", "language_code"))
              user.telegram_locale = telegram_locale if telegram_locale && (user.new_record? || user.telegram_locale.blank?)
              if user.new_record?
                user.telegram_username = message.dig("from", "username") rescue nil
                user.name = message.dig("from", "first_name") rescue nil if user.respond_to?(:name=)
                user.notification_channel = "telegram"
                user.registration_source = "telegram"
                user.save(validate: false) rescue nil
                Rails.logger.info "[Telegram::MainMenuProcessor] created user id=#{user.id} chat=#{chat_id}"
              elsif user.will_save_change_to_telegram_locale?
                user.save(validate: false) rescue nil
              end
            rescue => e
              Rails.logger.error "[Telegram::MainMenuProcessor] user create error: #{e.class} #{e.message}"
            end

            # [bot-menu-off] Отключено намеренно: пользуемся сайтом getcourt.co,
            # бот оставлен только для приглашений и карточки игры.
            # Раскомментировать, если решим вернуть функциональность в бот.
            # Telegram::Flows::ProfileFlow.start_onboarding(chat_id)
            Telegram::Handlers::MenuHandler.menu(chat_id) rescue nil
            nil

          when /\A\/register(?:@\w+)?\z/
            token = text.split(/\s+/, 2).last.to_s.strip
            user = token.present? ? User.find_by(telegram_registration_token: token) : nil

            if user
              telegram_locale = Telegram::I18n.locale_from_language_code(message.dig("from", "language_code"))
              telegram_username = message.dig("from", "username").to_s.presence

              begin
                User.transaction do
                  donor = User.where(telegram_chat_id: chat_id).where.not(id: user.id).first
                  Users::Merge.call(source: donor, target: user) if donor&.telegram_generated_email?
                  # Ник снимаем вместе с чатом: запись без chat_id всё равно ничего не
                  # получит, а оставшийся на ней ник делает дубль, из-за которого
                  # приглашение по @нику уходило не в тот аккаунт.
                  User.where(telegram_chat_id: chat_id).where.not(id: user.id)
                      .update_all(telegram_chat_id: nil, telegram_username: nil, updated_at: Time.current)

                  # Built after the merge: it may have filled the username and the locale
                  # from the bot account, and those must not be overwritten with stale values.
                  attributes = {
                    telegram_chat_id: chat_id.to_s,
                    telegram_registration_token: nil,
                    updated_at: Time.current
                  }
                  attributes[:telegram_username] = telegram_username || user.telegram_username
                  attributes[:telegram_locale] = telegram_locale if telegram_locale && user.telegram_locale.blank?
                  user.update_columns(attributes)
                end
              rescue => e
                Rails.logger.error "[Telegram::MainMenuProcessor] registration error: #{e.class} #{e.message}"
                locale = telegram_locale || Telegram::I18n::DEFAULT_LOCALE
                Telegram::Api.send_simple(chat_id, Telegram::I18n.t(:registration_failed, locale: locale), parse_mode: nil)
                return nil
              end
              locale = Telegram::Helpers::UserLookup.locale_for(chat_id)
              Telegram::Api.send_simple(chat_id, Telegram::I18n.t(:telegram_connected, locale: locale), parse_mode: nil)
              Telegram::Handlers::MenuHandler.menu(chat_id) rescue nil
            else
              locale = Telegram::I18n.locale_from_language_code(message.dig("from", "language_code")) || Telegram::I18n::DEFAULT_LOCALE
              Telegram::Api.send_simple(chat_id, Telegram::I18n.t(:registration_invalid, locale: locale), parse_mode: nil)
            end
            nil

          when /\A\/chat(@\w+)?\z/
            user = Telegram::Helpers::UserLookup.find_user(chat_id)
            if user
              Telegram::Chat::Flow.start(chat_id, user)
            else
              locale = Telegram::Helpers::UserLookup.locale_for(chat_id)
              Telegram::Api.send_simple(chat_id, Telegram::I18n.t(:user_not_found, locale: locale), parse_mode: nil)
            end
            nil

          when /\A\/stop(@\w+)?\z/
            user = Telegram::Helpers::UserLookup.find_user(chat_id)
            Telegram::Chat::Flow.stop(chat_id, user) if user
            nil

            # [bot-menu-off] Отключено намеренно: пользуемся сайтом getcourt.co,
            # бот оставлен только для приглашений и карточки игры.
            # Раскомментировать, если решим вернуть функциональность в бот.
            # when "/menu"
            #   Telegram::Handlers::MenuHandler.menu(chat_id) rescue nil
            #   nil

          else
            return nil if Telegram::Flows::ThreadsPlayRequestFlow.handle_message(message)

            # Режим чата ниже команд: команду бота ретранслировать нельзя, даже
            # незнакомую. Всё остальное — текст и вложения — забирает чат игры,
            # если он включён; если нет, Relay вернёт false и сообщение просто
            # никуда не пойдёт, как и раньше.
            Telegram::Chat::Relay.handle_message(message) unless text.start_with?("/")
            nil
          end
        rescue => e
          Rails.logger.error "[Telegram::MainMenuProcessor] handle_message error: #{e.class} #{e.message}\n#{e.backtrace.join("\n")}\nmessage: #{message.inspect}"
          raise
        end
      end
    end
  end
end
