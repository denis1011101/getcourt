Rails.application.routes.draw do
  post "/locale/dismiss-banner", to: "locale#dismiss_banner", as: :dismiss_locale_banner
  get "/locale/:locale", to: "locale#update", as: :set_locale, constraints: { locale: /en|ru|es/ }
  post "/telegram/web_app_auth", to: "telegram_auth#create", as: :telegram_web_app_auth
  get "/contacts", to: "pages#contacts", as: :contacts
  get "/mission",  to: "pages#mission",  as: :mission
  get "/partnership", to: "pages#partnership", as: :partnership
  post "/partnership", to: "pages#partnership_inquiry", as: :partnership_inquiry
  get "/privacy-policy", to: "pages#privacy_policy", as: :privacy_policy
  get "/tennis-formats-and-rules", to: "pages#tennis_formats_and_rules", as: :tennis_formats_and_rules
  get "/ntrp-level-guide", to: "pages#ntrp_level_guide", as: :ntrp_level_guide
  get "/api-and-mcp", to: "pages#api_and_mcp", as: :api_and_mcp
  get "/more", to: "pages#more", as: :more
  get "/coaches",  to: "coaches#index", as: :coaches
  post "/ai/chat", to: "ai_chat#chat", as: :ai_chat
  post "/score_recognitions", to: "score_recognitions#create", as: :score_recognitions
  get "tennis_life/index"

  # Публичная JSON-выдача игр и MCP-сервер поверх неё (B-12).
  namespace :api do
    namespace :v1 do
      resources :games, only: %i[index show], constraints: { id: /\d+/ }
    end
  end
  post "/mcp", to: "mcp#create", as: :mcp
  # geocoding quota status and reset
  get  "/geocoding/status", to: "geocoding#status",  as: :geocoding_status
  get  "/geocoding/reset",  to: "geocoding#reset_form", as: :geocoding_reset_form
  post "/geocoding/reset",  to: "geocoding#reset",   as: :geocoding_reset

  if Rails.env.production?
    post "/bot_webhook", to: "bot_webhook#create"
  else
    # In development/test we prefer polling. Keep webhook route commented for manual testing (ngrok).
  end

  get "/tennis_life", to: "tennis_life#index", as: :tennis_life
  # Классический вид убран; старые ссылки ведём на ленту.
  get "/tennis_life/classic", to: redirect("/tennis_life")
  get "/tennis_life/feed", to: "tennis_life#feed", as: :tennis_life_feed
  get "/tennis_life/statistics", to: "tennis_life#statistics", as: :tennis_life_statistics
  get "/tennis_life/highlight", to: "tennis_life#highlight", as: :tennis_life_highlight

  resource :account, only: %i[edit update destroy], controller: :users do
    get :games
    get :coach_schedule
    get :profile
    get :notifications
    get :security
    get :courts
    get :city_search
    post :regenerate_token
    post :dismiss_onboarding
  end

  # Личный токен к MCP-серверу: выпускает и отзывает его сам владелец аккаунта.
  resource :api_token, only: %i[show create destroy], path: "account/api_token" do
    post :send_code
    post :confirm
  end

  # Библиотека блоков тренировок — отдельный раздел личного кабинета.
  resources :training_blocks, only: %i[index create update destroy], path: "account/training_blocks"

  # Исходник редактора схемы корта: в браузере его исполняет ruby.wasm, чтобы
  # лимиты и нормализация схемы не расходились с сервером.
  get "wasm/court_diagram.rb" => "court_diagram_sources#show", as: :court_diagram_source

  resources :users, only: [ :index, :show ] do
    # Подсказки для поля выбора игрока (shared/user_picker).
    get :search, on: :collection
    resource :player_statistic, only: [ :show ]
  end

  post "/games/:game_id/player_statistics", to: "player_statistics#create_for_game", as: :game_player_statistics
  post "/games/:game_id/invitations", to: "game_invitations#create", as: :game_invitations
  get "/games/:game_id/share-card", to: "game_share_cards#show", as: :game_share_card
  get "/play_requests/:play_request_id/share-card", to: "play_request_share_cards#show", as: :play_request_share_card

  # auth
  get  "/sign_in",           to: "sessions#new",    as: :new_session
  post "/sign_in",           to: "sessions#create", as: :session
  get  "/sign_in/verify",    to: "sessions#verify", as: :verify_session
  post "/sign_in/verify",    to: "sessions#check"
  delete "/sign_out",        to: "sessions#destroy", as: :destroy_session
  delete "/sign_out",        to: "sessions#destroy", as: :sign_out
  resource :account_verification, only: %i[new create update]

  # Define your application routes per the DSL in https://guides.rubyonrails.org/routing.html

  # Reveal health status on /up that returns 200 if the app boots with no exceptions, otherwise 500.
  # Can be used by load balancers and uptime monitors to verify that the app is live.
  get "up" => "rails/health#show", as: :rails_health_check

  resources :courts, constraints: { id: /\d+/ } do
    member do
      post :approve
      post :reject
    end

    # Named `corrections` so the helpers stay distinct from the top-level
    # court_suggestions index below, which owns court_suggestions_path.
    resources :suggestions, only: %i[new create], controller: "court_suggestions", as: :corrections
    resources :photos, only: %i[create destroy], controller: "court_photos" do
      member do
        post :approve
        post :reject
      end
    end
    resource :rating, only: %i[create destroy], controller: "court_ratings"
  end
  resources :court_suggestions, only: %i[index show] do
    resource :approval, only: :create, controller: "court_suggestion_approvals"
    resource :rejection, only: :create, controller: "court_suggestion_rejections"
  end
  get "/courts(/:country_slug)(/:city_slug)", to: "courts#index", as: :courts_browse,
      constraints: { country_slug: /[a-z][a-z0-9-]*/, city_slug: /[a-z0-9-]+/ }
  resources :events, only: [ :show ], constraints: { id: /[a-z0-9-]+/ }
  root "games#index"
  resources :play_requests, only: %i[create show] do
    member do
      post :respond
      patch :close
      post :approve_city
    end
  end
  resources :games, except: [ :index ], constraints: { id: /\d+/ } do
    resource :weather, only: :show
    resource :scoreboard, only: %i[show create edit update], controller: "game_scoreboards" do
      post :score
      post :unscore
      post :tiebreak
      post :reset_tiebreak
      post :finish
    end

    member do
      post :toggle_urgent_player_search
      post :accept_coach_invitation
      post :decline_coach_invitation
    end

    collection do
      get :prebooking_fragment
      get :training_plan_fragment
    end

    resources :participations, only: [ :create, :destroy ] do
      collection do
        post :create_guest
        post :add_user
      end

      member do
        post :approve
        post :reject
      end
    end

    resources :prebookings, only: [] do
      collection do
        get :more
      end

      member do
        post :book
        post :assign
        post :cancel
        post :approve
        post :reject
      end
    end

    # Правки плана тренировки: их предлагают участники, а судьбу решает
    # организатор или голосование состава.
    resources :training_plan_proposals, only: %i[create update destroy] do
      member do
        post :approve
        post :reject
        post :vote
      end
    end

    resources :prebooking_cancellations, only: [ :create, :destroy ]
    resources :occurrence_settings, only: [ :create ]
    resources :coach_prebookings, only: [ :create, :destroy ]
    resources :media, only: %i[create update destroy], controller: "game_media"
  end
  get "/games(/:country_slug)(/:city_slug)", to: "games#index", as: :games_browse,
      constraints: { country_slug: /[a-z][a-z0-9-]*/, city_slug: /[a-z0-9-]+/ }
  resources :searches, only: [ :index ]
  resources :reports, only: %i[create]

  resources :tournaments do
    member do
      post :join
      post :leave
      post :select_bracket
      post :reset_bracket
      post :add_match
    end

    collection do
      get :options
    end

    resources :participants, only: %i[update destroy], controller: "tournament_participants"
  end

  # Render dynamic PWA files from app/views/pwa/* (remember to link manifest in application.html.erb)
  # get "manifest" => "rails/pwa#manifest", as: :pwa_manifest
  # get "service-worker" => "rails/pwa#service_worker", as: :pwa_service_worker

  # Defines the root path route ("/")
  # root "posts#index"
end
