require "test_helper"

class GamesControllerTest < ActionDispatch::IntegrationTest
  test "index is available without authentication" do
    get root_url

    assert_response :success
  end

  test "index loads featured match so the wallchart banner links to its event" do
    travel_to ApplicationHelper::WALLCHART_BANNER_UNTIL - 1.day do
      featured_match = FeaturedMatch.create!(
        tournament_label: "Roland Garros Final",
        player_left_name: "M. Andreeva",
        player_right_name: "M. Kostyuk",
        starts_at: 1.day.from_now,
        active: true
      )

      get root_url

      assert_response :success
      assert_equal featured_match, @controller.instance_variable_get(:@featured_match)
      assert_includes @response.body, event_path(featured_match)
      assert_not_includes @response.body, "featured-match-banner"
      assert_not_includes @response.body, "wallchart26.com"
    end
  end

  test "wallchart banner opts out of turbo prefetch to avoid inflating event views" do
    travel_to ApplicationHelper::WALLCHART_BANNER_UNTIL - 1.day do
      FeaturedMatch.create!(
        tournament_label: "Roland Garros Final",
        player_left_name: "M. Andreeva",
        player_right_name: "M. Kostyuk",
        starts_at: 1.day.from_now,
        active: true
      )

      get root_url

      assert_response :success
      assert_select "a[data-turbo-prefetch='false']"
    end
  end

  test "index loads featured match on the exact wallchart cutoff date" do
    travel_to ApplicationHelper::WALLCHART_BANNER_UNTIL do
      featured_match = FeaturedMatch.create!(
        tournament_label: "Roland Garros Final",
        player_left_name: "M. Andreeva",
        player_right_name: "M. Kostyuk",
        starts_at: 1.day.from_now,
        active: true
      )

      get root_url

      assert_response :success
      assert_equal featured_match, @controller.instance_variable_get(:@featured_match)
      assert_includes @response.body, "featured-match-banner"
      assert_not_includes @response.body, "wallchart26.com"
      assert_select "a[data-turbo-prefetch='false']"
    end
  end

  test "show renders win chances once two players carry a rating" do
    owner = User.create!(email: "chances_owner@example.com", name: "Chances Owner")
    rival = User.create!(email: "chances_rival@example.com", name: "Chances Rival")
    owner.create_player_statistic!(singles_rating: 1600.0)
    rival.create_player_statistic!(singles_rating: 1400.0)

    game = Game.create!(court: courts(:one), user: owner, date: Date.yesterday, time: "10:00")
    [ owner, rival ].each { |user| Participation.create!(game: game, user: user, status: "approved") }

    get game_url(game)

    assert_response :success
    assert_select "[data-testid=?]", "game-win-chances"
    assert_includes @response.body, "Chances Owner"
  end

  test "show explains the win chances when nobody has a rating" do
    owner = User.create!(email: "no_chances_owner@example.com", name: "No Chances Owner")
    rival = User.create!(email: "no_chances_rival@example.com", name: "No Chances Rival")

    game = Game.create!(court: courts(:one), user: owner, date: Date.yesterday, time: "10:00")
    [ owner, rival ].each { |user| Participation.create!(game: game, user: user, status: "approved") }

    get game_url(game)

    assert_response :success
    assert_select "[data-testid=?]", "game-win-chances"
    assert_select "[data-testid=?]", "game-win-chances-pending" do |elements|
      assert_includes elements.first.text, I18n.t("games.show.win_chances.pending.not_enough_ratings")
    end
    assert_includes @response.body, I18n.t("games.show.win_chances.preview.splits")
  end

  test "create requires authentication" do
    assert_no_difference("Game.count") do
      post games_url, params: { game: { court_id: courts(:one).id, date: Date.current + 1.day, time: "18:00" } }
    end

    assert_redirected_to new_session_path
  end

  test "authenticated user can create game" do
    post session_url, params: { email: "games_test_user@example.com" }

    assert_difference("Game.count", 1) do
      post games_url, params: {
        game: {
          court_id: courts(:one).id,
          date: Date.current + 1.day,
          time: "18:00",
          recurring: "0",
          players_count: "4"
        }
      }
    end

    assert_redirected_to game_path(Game.order(:id).last)
  end

  # Календарь формы отдаёт список отмеченных дат, а игра создаётся одна: самая
  # ранняя дата становится её датой, остальные — расписанием повторов.
  test "several dates picked in the calendar make one repeating game" do
    post session_url, params: { email: "games_calendar_user@example.com" }

    assert_difference("Game.count", 1) do
      post games_url, params: {
        game: {
          court_id: courts(:one).id,
          dates: "2026-09-10,2026-09-07",
          date: "2026-09-07",
          time: "18:00",
          recurring: "1"
        }
      }
    end

    game = Game.order(:id).last
    assert_equal Date.new(2026, 9, 7), game.date
    assert_equal [ 1, 4 ], game.recurrence_days
  end

  # «Пн и чт на этой неделе, пн и ср на следующей» — расписание, которое в дни
  # недели не укладывается: сохраняем сами отмеченные даты.
  test "an irregular set of dates is saved as the schedule of one game" do
    post session_url, params: { email: "games_calendar_irregular_user@example.com" }

    assert_difference("Game.count", 1) do
      post games_url, params: {
        game: {
          court_id: courts(:one).id,
          dates: "2026-09-07,2026-09-10,2026-09-14,2026-09-16",
          time: "18:00",
          recurring: "0"
        }
      }
    end

    game = Game.order(:id).last
    assert_equal Date.new(2026, 9, 7), game.date
    assert_equal %w[2026-09-07 2026-09-10 2026-09-14 2026-09-16], game.occurrence_dates
    assert_equal Date.new(2026, 9, 16), game.ends_on
    assert game.series?
  end

  test "the monthly box carries the ticked dates into the next months" do
    post session_url, params: { email: "games_calendar_monthly_user@example.com" }
    post games_url, params: {
      game: {
        court_id: courts(:one).id,
        dates: "2026-09-07,2026-09-10",
        time: "18:00",
        recurring: "0",
        recurring_monthly: "1"
      }
    }

    game = Game.order(:id).last
    assert game.recurring_monthly?
    assert_nil game.ends_on
    assert game.occurrence_date?(Date.new(2026, 10, 10))
  end

  test "a one-off game saved from the calendar keeps a single date" do
    post session_url, params: { email: "games_calendar_one_off_user@example.com" }

    post games_url, params: {
      game: {
        court_id: courts(:one).id,
        dates: "2026-09-07",
        date: "2026-09-07",
        time: "18:00",
        recurring: "0"
      }
    }

    game = Game.order(:id).last
    assert_equal Date.new(2026, 9, 7), game.date
    assert_equal [], game.recurrence_days
  end

  test "editing the calendar rewrites the schedule of the same game" do
    post session_url, params: { email: "games_calendar_edit_user@example.com" }
    post games_url, params: {
      game: { court_id: courts(:one).id, dates: "2026-09-07", date: "2026-09-07", time: "18:00", recurring: "1" }
    }
    game = Game.order(:id).last

    assert_no_difference("Game.count") do
      patch game_url(game), params: {
        game: { court_id: courts(:one).id, dates: "2026-09-07,2026-09-09,2026-09-11", time: "18:00", recurring: "1" }
      }
    end

    assert_equal Date.new(2026, 9, 7), game.reload.date
    assert_equal [ 1, 3, 5 ], game.recurrence_days
  end

  # Тренер подтверждает даты в том же календаре, что и предзапись игроков, и
  # видеть его должен у любой серии — не только у недельной.
  test "show draws the coach calendar for a monthly series without player prebooking" do
    coach = User.create!(email: "monthly-series-coach@example.com", coach: true)
    game = Game.create!(court: courts(:one), user: users(:one), coach: coach, with_coach: true, time: "18:00",
                        date: Date.new(2026, 9, 7), occurrence_dates: %w[2026-09-07], recurring_monthly: true)
    game.update!(coach_invitation_status: "accepted")
    post session_url, params: { email: coach.email }

    travel_to Time.zone.local(2026, 9, 8, 12, 0) do
      get game_url(game)
    end

    assert_response :success
    assert_select "[data-testid=?]", "prebooking-calendar"
  ensure
    coach&.destroy
  end

  test "create rejects surface or environment not offered by the court" do
    post session_url, params: { email: "games_surface_user@example.com" }
    court = Court.create!(name: "Clay outdoor", surfaces: %w[clay], outdoor: true, indoor: false)

    assert_no_difference("Game.count") do
      post games_url, params: {
        game: {
          court_id: court.id,
          date: Date.current + 1.day,
          time: "18:00",
          surface: "hard",
          environment: "indoor"
        }
      }
    end

    assert_response :unprocessable_entity
  end

  test "create accepts surface and environment offered by the court" do
    post session_url, params: { email: "games_surface_ok_user@example.com" }
    court = Court.create!(name: "Clay outdoor ok", surfaces: %w[clay], outdoor: true, indoor: false)

    assert_difference("Game.count", 1) do
      post games_url, params: {
        game: {
          court_id: court.id,
          date: Date.current + 1.day,
          time: "18:00",
          surface: "clay",
          environment: "outdoor"
        }
      }
    end

    game = Game.order(:id).last
    assert_equal "clay", game.surface
    assert_equal "outdoor", game.environment
  end

  test "new form shows players search option" do
    post session_url, params: { email: "games_form_user@example.com" }

    get new_game_url

    assert_response :success
    assert_includes response.body, "Players search"
  end

  test "new form includes hidden prebooking field" do
    post session_url, params: { email: "games_form_hidden_prebooking@example.com" }

    get new_game_url

    assert_response :success
    assert_select 'input[type="hidden"][name="game[prebooking_enabled]"][value="0"]'
    assert_select "#game_prebooking_enabled", 1
  end

  test "prebooking fragment includes hidden prebooking field when recurring is disabled" do
    post session_url, params: { email: "games_fragment_hidden_prebooking@example.com" }

    get prebooking_fragment_games_url, params: { recurring: "0" }

    assert_response :success
    assert_select 'input[type="hidden"][name="game[prebooking_enabled]"][value="0"]'
    assert_select "#game_prebooking_enabled", 0
  end

  # ---- pagination ---------------------------------------------------------

  test "index assigns @pagy" do
    get root_url

    assert_not_nil assigns(:pagy)
  end

  test "index shows at most 12 games per page" do
    # 2 fixture games + 11 new = 13 total → page 1 must have ≤ 12
    11.times { |i| Game.create!(court: courts(:one), user: users(:one), date: Date.current + (i + 3).days, time: "10:00") }

    get root_url

    assert_response :success
    assert assigns(:games).size <= 12
  end

  test "results summary shows total games count instead of current page size" do
    initial_count = Game.count
    11.times { |i| Game.create!(court: courts(:one), user: users(:one), date: Date.current + (i + 3).days, time: "10:00") }

    get root_url

    assert_response :success
    assert_select "[data-testid='results-summary']", text: "#{initial_count + 11} games"
  end

  test "results summary counts all filtered requests alongside games" do
    ([ "Padel" ] * 7 + [ "Tennis" ]).each_with_index do |sport, index|
      PlayRequest.create!(
        user: users(:one), kind: "partner", sport: sport, city: "Canggu",
        description: "Looking for a partner", source_url: "https://www.threads.com/@player/post/summary#{index}",
        published_at: Time.current
      )
    end

    get root_url

    assert_response :success
    assert_select "[data-testid='results-summary']", text: "#{Game.count} games · 8 requests"
    assert_select "#play-requests article", count: 6

    get root_url(requests_page: 2, sport: "Padel")

    assert_response :success
    assert_select "[data-testid='results-summary']", text: "7 requests · Padel"
    assert_select "#play-requests article", count: 1
  end

  test "index page 2 returns overflow games" do
    11.times { |i| Game.create!(court: courts(:one), user: users(:one), date: Date.current + (i + 3).days, time: "10:00") }

    get root_url, params: { page: 2 }

    assert_response :success
    assert assigns(:games).size >= 1
  end

  test "index with_spots filter still paginates" do
    get root_url, params: { with_spots: "1" }

    assert_response :success
    assert_not_nil assigns(:pagy)
  end

  test "index db path orders upcoming games before past games" do
    court = Court.create!(name: "Ordering Court", moderation_status: "approved", city_name: "Ordertown")
    past_game = Game.create!(court: court, user: users(:one), date: Date.current - 2.days, time: "10:00")
    future_game = Game.create!(court: court, user: users(:one), date: Date.current + 2.days, time: "10:00")
    recurring_game = Game.create!(court: court, user: users(:one), recurring: true, date: Date.current - 10.days, time: "09:00")

    get root_url

    assert_response :success
    game_ids = assigns(:games).map(&:id)
    assert_operator game_ids.index(future_game.id), :<, game_ids.index(past_game.id)
    assert_operator game_ids.index(recurring_game.id), :<, game_ids.index(past_game.id)
  ensure
    past_game&.destroy
    future_game&.destroy
    recurring_game&.destroy
    court&.destroy
  end

  test "index sorts local city games by proximity to user city coordinates" do
    city = City.create!(
      name: "Testville",
      country_code: "TV",
      latitude: 55.0,
      longitude: 37.0,
      population: 100_000
    )
    near_court = Court.create!(name: "Near Testville Court", moderation_status: "approved", city_name: "Testville", coordinates: "55.01,37.01")
    far_court = Court.create!(name: "Far Testville Court", moderation_status: "approved", city_name: "Testville", coordinates: "56.00,38.00")
    far_game = Game.create!(court: far_court, user: users(:one), date: Date.current + 1.day, time: "10:00")
    near_game = Game.create!(court: near_court, user: users(:one), date: Date.current + 1.day, time: "11:00")

    post session_url, params: { email: "testville_player@example.com" }
    User.find_by!(email: "testville_player@example.com").update_column(:city_name, "Testville")
    get root_url

    assert_response :success
    game_ids = assigns(:games).map(&:id)
    assert_operator game_ids.index(near_game.id), :<, game_ids.index(far_game.id)
  ensure
    far_game&.destroy
    near_game&.destroy
    far_court&.destroy
    near_court&.destroy
    city&.destroy
  end

  test "index city sort keeps local upcoming games before local past games" do
    city = City.create!(
      name: "Timeville",
      country_code: "TV",
      latitude: 55.0,
      longitude: 37.0,
      population: 100_000
    )
    court = Court.create!(name: "Timeville Court", moderation_status: "approved", city_name: "Timeville", coordinates: "55.00,37.00")
    past_game = Game.create!(court: court, user: users(:one), date: Date.current - 1.day, time: "10:00")
    future_game = Game.create!(court: court, user: users(:one), date: Date.current + 1.day, time: "10:00")

    post session_url, params: { email: "timeville_player@example.com" }
    User.find_by!(email: "timeville_player@example.com").update_column(:city_name, "Timeville")
    get root_url

    assert_response :success
    game_ids = assigns(:games).map(&:id)
    assert_operator game_ids.index(future_game.id), :<, game_ids.index(past_game.id)
  ensure
    past_game&.destroy
    future_game&.destroy
    court&.destroy
    city&.destroy
  end

  test "index city filter still paginates" do
    Court.create!(name: "London Court", moderation_status: "approved", city_name: "London")

    get root_url, params: { city: "London" }

    assert_response :success
    assert_not_nil assigns(:pagy)
  end

  test "index country filter shows full country name in summary and filters games" do
    city_ids = []
    city_ids << City.create!(name: "Kitzbuhel", country_code: "AT", population: 8_000).id
    city_ids << City.create!(name: "Yekaterinburg", country_code: "RU", population: 1_500_000).id
    austrian_court = Court.create!(name: "Kitz Court", city_name: "Kitzbuhel", moderation_status: "approved", approved_at: Time.current)
    russian_court = Court.create!(name: "Ekb Court", city_name: "Yekaterinburg", moderation_status: "approved", approved_at: Time.current)
    austrian_game = Game.create!(court: austrian_court, user: users(:one), date: Date.current + 1.day, time: "10:00")
    russian_game = Game.create!(court: russian_court, user: users(:one), date: Date.current + 2.days, time: "11:00")

    get games_browse_url(country_slug: "austria")

    assert_response :success
    assert_includes assigns(:games), austrian_game
    assert_not_includes assigns(:games), russian_game
    assert_select "[data-testid='results-summary']", text: /Austria/
  ensure
    austrian_game&.destroy
    russian_game&.destroy
    austrian_court&.destroy
    russian_court&.destroy
    City.where(id: city_ids).delete_all if city_ids
  end

  test "country to city mapping prefers the most populous matching city" do
    city_ids = []
    city_ids << City.create!(name: "Minsk", country_code: "BY", population: 1_742_124).id
    city_ids << City.create!(name: "Minsk", country_code: "RU", population: 0).id
    city_ids << City.create!(name: "Yekaterinburg", country_code: "RU", population: 1_500_000).id
    minsk_court = Court.create!(name: "Minsk Court", city_name: "Minsk", moderation_status: "approved", approved_at: Time.current)
    ekb_court = Court.create!(name: "Ekb Court", city_name: "Yekaterinburg", moderation_status: "approved", approved_at: Time.current)
    minsk_game = Game.create!(court: minsk_court, user: users(:one), date: Date.current + 1.day, time: "10:00")
    ekb_game = Game.create!(court: ekb_court, user: users(:one), date: Date.current + 2.days, time: "11:00")

    get games_browse_url(country_slug: "russia")

    assert_response :success
    assert_not_includes assigns(:cities), "Minsk"
    assert_includes assigns(:games), ekb_game
    assert_not_includes assigns(:games), minsk_game
  ensure
    minsk_game&.destroy
    ekb_game&.destroy
    minsk_court&.destroy
    ekb_court&.destroy
    City.where(id: city_ids).delete_all if city_ids
  end

  test "query location filters redirect to pretty games url without commit parameter" do
    city_ids = []
    city_ids << City.create!(name: "Yekaterinburg", country_code: "RU", population: 1_500_000).id
    court = Court.create!(name: "Ekb Court", city_name: "Yekaterinburg", moderation_status: "approved", approved_at: Time.current)
    Game.create!(court: court, user: users(:one), date: Date.current + 1.day, time: "10:00")

    get root_url, params: { country: "RU", city: "Yekaterinburg", commit: "Search" }

    assert_redirected_to games_browse_path(country_slug: "russia", city_slug: "yekaterinburg")
  ensure
    Game.where(court_id: court&.id).delete_all
    court&.destroy
    City.where(id: city_ids).delete_all if city_ids
  end

  test "pretty games url for a known city without games renders the page instead of redirecting" do
    city_ids = []
    city_ids << City.create!(name: "Tbilisi", country_code: "GE", population: 1_049_498).id
    court = Court.create!(name: "Vake Court", city_name: "Tbilisi", moderation_status: "approved", approved_at: Time.current)

    get games_browse_url(country_slug: "georgia", city_slug: "tbilisi")

    assert_response :success
    assert_empty assigns(:games)
    assert_select "[data-testid='results-summary']", text: /Tbilisi/
  ensure
    court&.destroy
    City.where(id: city_ids).delete_all if city_ids
  end

  test "pretty games url resolves a geocoder spelling that is absent from the City table" do
    court = Court.create!(name: "Vake Court", city_name: "T'bilisi", moderation_status: "approved", approved_at: Time.current)

    get games_browse_url(country_slug: "georgia", city_slug: "t-bilisi")

    assert_response :success
    assert_empty assigns(:games)
    assert_select "[data-testid='results-summary']", text: /T'bilisi/
  ensure
    court&.destroy
  end

  test "pretty games url responds 404 for a country or city unknown to the app" do
    city_ids = []
    city_ids << City.create!(name: "Yekaterinburg", country_code: "RU", population: 1_500_000).id
    court = Court.create!(name: "Ekb Court", city_name: "Yekaterinburg", moderation_status: "approved", approved_at: Time.current)

    get games_browse_url(country_slug: "turkey")
    assert_response :not_found

    get games_browse_url(country_slug: "turkey", city_slug: "istanbul")
    assert_response :not_found

    get games_browse_url(country_slug: "russia", city_slug: "istanbul")
    assert_response :not_found
  ensure
    court&.destroy
    City.where(id: city_ids).delete_all if city_ids
  end

  test "pretty games url renders canonical title and description for location" do
    city_ids = []
    city_ids << City.create!(name: "Yekaterinburg", country_code: "RU", population: 1_500_000).id
    court = Court.create!(name: "Ekb Court", city_name: "Yekaterinburg", moderation_status: "approved", approved_at: Time.current)
    Game.create!(court: court, user: users(:one), date: Date.current + 1.day, time: "10:00")

    get games_browse_url(country_slug: "russia", city_slug: "yekaterinburg", host: "ru.getcourt.co")

    assert_response :success
    assert_select "title", text: "Теннисные игры в Yekaterinburg, Russia — GetCourt"
    assert_select "meta[name='description'][content='Найдите игры в теннис, падел, настольный теннис и сквош в Yekaterinburg, Russia. Присоединяйтесь к матчу или создайте свой на GetCourt.']", count: 1
    assert_select "link[rel='canonical'][href='https://ru.getcourt.co/games/russia/yekaterinburg']", count: 1
    assert_select "link[rel='alternate'][hreflang='en'][href='https://getcourt.co/games/russia/yekaterinburg']", count: 1
    assert_select "link[rel='alternate'][hreflang='ru'][href='https://ru.getcourt.co/games/russia/yekaterinburg']", count: 1
    assert_select "link[rel='alternate'][hreflang='es'][href='https://es.getcourt.co/games/russia/yekaterinburg']", count: 1
    assert_select "link[rel='alternate'][hreflang='x-default'][href='https://getcourt.co/games/russia/yekaterinburg']", count: 1
    assert_select "meta[property='og:image'][content='https://ru.getcourt.co/og-image.png']", count: 1
  ensure
    Game.where(court_id: court&.id).delete_all
    court&.destroy
    City.where(id: city_ids).delete_all if city_ids
  end

  test "main english domain is canonical and has hreflang alternates" do
    get root_url(host: "getcourt.co")

    assert_response :success
    assert_select "link[rel='canonical'][href='https://getcourt.co/']", count: 1
    assert_select "link[rel='alternate'][hreflang='en'][href='https://getcourt.co/']", count: 1
    assert_select "link[rel='alternate'][hreflang='ru'][href='https://ru.getcourt.co/']", count: 1
    assert_select "link[rel='alternate'][hreflang='es'][href='https://es.getcourt.co/']", count: 1
    assert_select "link[rel='alternate'][hreflang='x-default'][href='https://getcourt.co/']", count: 1
  end

  test "en subdomain canonicalizes to main domain" do
    get root_url(host: "en.getcourt.co")

    assert_response :success
    assert_select "link[rel='canonical'][href='https://getcourt.co/']", count: 1
  end

  test "spanish locale subdomain is indexable" do
    get root_url(host: "es.getcourt.co")

    assert_response :success
    assert_select "html[lang='es']", count: 1
    assert_select "meta[name='robots'][content='index, follow']", count: 1
  end

  test "unsupported locale subdomain is noindex" do
    get root_url(host: "it.getcourt.co")

    assert_response :success
    assert_select "link[rel='canonical'][href='https://getcourt.co/']", count: 1
    assert_select "meta[name='robots'][content='noindex, follow']", count: 1
  end

  test "index renders location filters stimulus payload for client-side city updates" do
    city_ids = []
    city_ids << City.create!(name: "Kitzbuhel", country_code: "AT", population: 8_000).id
    city_ids << City.create!(name: "Yekaterinburg", country_code: "RU", population: 1_500_000).id
    kitz = Court.create!(name: "Kitz Court", city_name: "Kitzbuhel", moderation_status: "approved", approved_at: Time.current)
    ekb = Court.create!(name: "Ekb Court", city_name: "Yekaterinburg", moderation_status: "approved", approved_at: Time.current)
    Game.create!(court: kitz, user: users(:one), date: Date.current + 1.day, time: "10:00")
    Game.create!(court: ekb, user: users(:one), date: Date.current + 1.day, time: "11:00")

    get root_url

    assert_response :success
    assert_includes response.body, 'data-controller="location-filters"'
    assert_includes response.body, "Kitzbuhel"
    assert_includes response.body, "Yekaterinburg"
  ensure
    Game.where(court_id: [ kitz&.id, ekb&.id ].compact).delete_all
    Court.where(name: [ "Kitz Court", "Ekb Court" ]).delete_all
    City.where(id: city_ids).delete_all if city_ids
  end

  test "country with no games never shows another country's urgent games" do
    Court.create!(name: "Oslo Court", city_name: "Oslo", country_code: "NO", moderation_status: "approved")
    lisbon = Court.create!(name: "Lisbon Court", city_name: "Lisbon", country_code: "PT", moderation_status: "approved")
    urgent = Game.create!(user: users(:one), court: lisbon, date: Date.tomorrow, time: "18:00", urgent_player_search: true)

    get games_browse_path(country_slug: "norway", looking_for_players: "1")
    assert_response :success
    assert_empty assigns(:games)
    assert_select "select[name='country'] option[value='NO'][selected]"

    get games_browse_path(country_slug: "portugal", looking_for_players: "1")
    assert_response :success
    assert_equal [ urgent ], assigns(:games).to_a
  end

  test "country and city filters distinguish courts in namesake cities" do
    canada = Court.create!(name: "London Canada Court", city_name: "London", country_code: "CA", moderation_status: "approved")
    united_kingdom = Court.create!(name: "London UK Court", city_name: "London", country_code: "GB", moderation_status: "approved")
    canadian_game = Game.create!(user: users(:one), court: canada, date: Date.tomorrow)
    british_game = Game.create!(user: users(:one), court: united_kingdom, date: Date.tomorrow)

    get games_browse_path(country_slug: "canada", city_slug: "london")
    assert_response :success
    assert_equal [ canadian_game ], assigns(:games).to_a

    get games_browse_path(country_slug: "united-kingdom", city_slug: "london")
    assert_response :success
    assert_equal [ british_game ], assigns(:games).to_a
  end

  test "index renders english country names for georgia and monaco in filters" do
    city_ids = []
    city_ids << City.create!(name: "Tbilisi", country_code: "GE", population: 1_100_000).id
    city_ids << City.create!(name: "Monaco", country_code: "MC", population: 38_000).id
    tbilisi = Court.create!(name: "Tbilisi Court", city_name: "Tbilisi", moderation_status: "approved", approved_at: Time.current)
    monaco = Court.create!(name: "Monte Carlo Court", city_name: "Monaco", moderation_status: "approved", approved_at: Time.current)
    Game.create!(court: tbilisi, user: users(:one), date: Date.current + 1.day, time: "10:00")
    Game.create!(court: monaco, user: users(:one), date: Date.current + 1.day, time: "11:00")

    get root_url

    assert_response :success
    assert_select "select[name='country'] option", text: "Georgia"
    assert_select "select[name='country'] option", text: "Monaco"
  ensure
    Game.where(court_id: [ tbilisi&.id, monaco&.id ].compact).delete_all
    Court.where(name: [ "Tbilisi Court", "Monte Carlo Court" ]).delete_all
    City.where(id: city_ids).delete_all if city_ids
  end

  test "index prefers japan over haiti for koto in filters" do
    city_ids = []
    city_ids << City.create!(name: "Koto", country_code: "JP", population: 500_000).id
    city_ids << City.create!(name: "Koto", country_code: "HT", population: 600_000).id
    koto = Court.create!(name: "Koto Court", city_name: "Koto", moderation_status: "approved", approved_at: Time.current)
    Game.create!(court: koto, user: users(:one), date: Date.current + 1.day, time: "10:00")

    get root_url

    assert_response :success
    assert_select "select[name='country'] option", text: "Japan"
    assert_select "select[name='country'] option", text: "Haiti", count: 0
  ensure
    Game.where(court_id: koto&.id).delete_all
    Court.where(name: "Koto Court").delete_all
    City.where(id: city_ids).delete_all if city_ids
  end

  test "owner can update own game" do
    post session_url, params: { email: "owner_update@example.com" }
    owner = User.find_by!(email: "owner_update@example.com")
    game = Game.create!(court: courts(:one), user: owner, date: Date.current + 2.days, time: "10:00")

    patch game_url(game), params: {
      game: {
        court_id: game.court_id,
        date: game.date,
        time: "10:00",
        players_count: "6"
      }
    }

    assert_redirected_to game_path(game)
    assert_equal 6, game.reload.players_count
  end

  test "edit form keeps a saved players count outside the 2/4 presets" do
    post session_url, params: { email: "owner_players_six@example.com" }
    owner = User.find_by!(email: "owner_players_six@example.com")
    game = Game.create!(court: courts(:one), user: owner, date: Date.current + 2.days, time: "10:00", players_count: 6)

    get edit_game_url(game)

    assert_response :success
    assert_select "select#game_players_count option[selected][value='6']"
  end

  test "owner can leave players count unchosen and the game page says so" do
    post session_url, params: { email: "owner_players_blank@example.com" }
    owner = User.find_by!(email: "owner_players_blank@example.com")
    game = Game.create!(court: courts(:one), user: owner, date: Date.current + 2.days, time: "10:00", players_count: 4)

    patch game_url(game), params: { game: { court_id: game.court_id, date: game.date, time: "10:00", players_count: "" } }

    assert_redirected_to game_path(game)
    assert_nil game.reload.players_count

    get game_url(game)
    assert_response :success
    assert_includes response.body, I18n.t("games.badges.players_count_pending", taken: 0)
  end

  test "owner can save a comment and it is rendered escaped on the game page" do
    post session_url, params: { email: "comment_owner@example.com" }
    owner = User.find_by!(email: "comment_owner@example.com")
    game = Game.create!(court: courts(:one), user: owner, date: Date.current + 2.days, time: "10:00")

    patch game_url(game), params: {
      game: {
        court_id: game.court_id,
        date: game.date,
        time: "10:00",
        comment: "Balls are on me\n<b>entrance from the yard</b>"
      }
    }

    assert_redirected_to game_path(game)
    assert_equal "Balls are on me\n<b>entrance from the yard</b>", game.reload.comment

    get game_url(game)

    assert_response :success
    assert_select '[data-testid="game-comment"]', 1
    assert_includes @response.body, "&lt;b&gt;entrance from the yard&lt;/b&gt;"
    assert_not_includes @response.body, "<b>entrance from the yard</b>"
  end

  # ---- court picker -------------------------------------------------------

  test "game form narrows the court list down with country and city selects" do
    london = Court.create!(name: "Queen's Club", city_name: "Greater London", moderation_status: "approved")
    new_york = Court.create!(name: "Milstein Center", city_name: "New York", moderation_status: "approved")
    post session_url, params: { email: "court-picker-user@example.com" }

    get new_game_url

    assert_response :success
    assert_select "#court_country option[value=GB]", text: "United Kingdom"
    assert_select "#court_country option[value=US]", text: "United States"
    assert_select "#court_city option[value=?]", "Greater London"
    assert_select "#court_city option[value=?]", "New York"
    # Фильтры живут только в браузере, поэтому в параметры игры попадать не должны.
    assert_select "#court_country[name]", 0
    assert_select "#court_city[name]", 0
  ensure
    london&.destroy
    new_york&.destroy
  end

  test "game form starts from the city of the player even when it is spelled differently" do
    local = Court.create!(name: "Ural Tennis", city_name: "Yekaterinburg", moderation_status: "approved")
    far = Court.create!(name: "Milstein Center", city_name: "New York", moderation_status: "approved")
    post session_url, params: { email: "court-picker-local@example.com" }
    User.find_by(email: "court-picker-local@example.com").update!(city_name: "Ekaterinburg")

    get new_game_url

    assert_response :success
    assert_select "#court_city option[value=?][selected=selected]", "Yekaterinburg"
  ensure
    local&.destroy
    far&.destroy
  end

  test "editing a game starts from the country and city of its court" do
    owner = User.create!(email: "court-picker-edit@example.com")
    london = Court.create!(name: "Queen's Club", city_name: "Greater London", moderation_status: "approved")
    far = Court.create!(name: "Milstein Center", city_name: "New York", moderation_status: "approved")
    game = Game.create!(court: london, user: owner, date: Date.current + 1.day, time: "10:00")
    post session_url, params: { email: owner.email }

    get edit_game_url(game)

    assert_response :success
    assert_select "#court_country option[value=GB][selected=selected]"
    assert_select "#court_city option[value=?][selected=selected]", "Greater London"
  ensure
    game&.destroy
    london&.destroy
    far&.destroy
    owner&.destroy
  end

  test "game form skips the location selects when every court sits in one city" do
    only = Court.create!(name: "Queen's Club", city_name: "Greater London", moderation_status: "approved")
    Court.where.not(id: only.id).update_all(city_name: "Greater London")
    post session_url, params: { email: "court-picker-single-city@example.com" }

    get new_game_url

    assert_response :success
    assert_select "#court_country", 0
    assert_select "#court_city", 0
  ensure
    only&.destroy
  end

  test "game form carries the street of every court so the picker can tell namesakes apart" do
    greenwich = Court.create!(name: "Squash Territory", city_name: "Yekaterinburg", street: "8 Marta St 46",
                              moderation_status: "approved")
    elmash = Court.create!(name: "Squash Territory", city_name: "Yekaterinburg", street: "Kosmonavtov Ave 108",
                           moderation_status: "approved")
    post session_url, params: { email: "court-picker-street@example.com" }

    get new_game_url

    assert_response :success
    courts = JSON.parse(css_select("[data-court-picker-courts-value]").first["data-court-picker-courts-value"])
    streets = courts.select { |court| court["name"] == "Squash Territory" }.map { |court| court["street"] }
    assert_equal [ "8 Marta St 46", "Kosmonavtov Ave 108" ], streets.sort
  ensure
    greenwich&.destroy
    elmash&.destroy
  end

  test "game form offers the comment field" do
    post session_url, params: { email: "comment_form_user@example.com" }

    get new_game_url

    assert_response :success
    assert_select "textarea[name='game[comment]'][maxlength='500']", 1
  end

  test "index card shows the comment as a single truncated line" do
    owner = User.create!(email: "comment_card_owner@example.com")
    Game.create!(
      court: courts(:one),
      user: owner,
      date: Date.current + 2.days,
      time: "10:00",
      comment: "#{'a' * 200}\nsecond line"
    )

    get root_url

    assert_response :success
    assert_select '[data-testid="game-card-comment"]', 1 do |elements|
      text = elements.first.text.strip
      assert_operator text.length, :<=, 80
      assert_includes text, "..."
    end
  end

  test "owner can toggle players search on and off" do
    post session_url, params: { email: "owner_urgent_toggle@example.com" }
    owner = User.find_by!(email: "owner_urgent_toggle@example.com")
    game = Game.create!(court: courts(:one), user: owner, date: Date.current + 2.days, time: "10:00")

    assert_not game.urgent_player_search?

    post toggle_urgent_player_search_game_url(game)
    assert_redirected_to game_path(game)
    assert game.reload.urgent_player_search?

    post toggle_urgent_player_search_game_url(game)
    assert_redirected_to game_path(game)
    assert_not game.reload.urgent_player_search?
  end

  test "players search stays off and explains itself while the court is unchosen" do
    post session_url, params: { email: "owner_urgent_no_court@example.com" }
    owner = User.find_by!(email: "owner_urgent_no_court@example.com")
    game = Game.create!(user: owner, date: Date.current + 2.days, time: "10:00")

    post toggle_urgent_player_search_game_url(game)

    assert_redirected_to game_path(game)
    assert_not game.reload.urgent_player_search?
    assert_match(/until a court is chosen/, flash[:alert])
  end

  test "non-owner cannot toggle players search" do
    owner = User.create!(email: "owner_forbidden_urgent@example.com")
    game = Game.create!(court: courts(:one), user: owner, date: Date.current + 2.days, time: "10:00")

    post session_url, params: { email: "stranger_forbidden_urgent@example.com" }
    post toggle_urgent_player_search_game_url(game)

    assert_response :forbidden
    assert_not game.reload.urgent_player_search?
  end

  test "owner sees onboarding checklist with the correct actions" do
    owner = User.create!(email: "onboarding_owner@example.com")
    game = Game.create!(court: courts(:one), user: owner, date: Date.current + 2.days, time: "10:00", players_count: 4)
    post session_url, params: { email: owner.email }

    get game_url(game)

    assert_response :success
    assert_select '[data-testid="game-onboarding"]', 1
    assert_select '[data-testid="onboarding-join"] form[action=?][method="post"][data-turbo="false"]', game_participations_path(game)
    assert_select '[data-testid="onboarding-city"] a[href=?]', profile_account_path
    assert_select '[data-testid="onboarding-telegram"] a[href=?]', notifications_account_path
    assert_select '[data-testid="onboarding-player_search"] form[action=?][method="post"]', toggle_urgent_player_search_game_path(game)
    # The announce card carries its own heading and explanation instead of a lone button.
    assert_includes @response.body, ERB::Util.html_escape(I18n.t("games.show.onboarding.items.player_search.announce_title"))
    assert_includes @response.body, ERB::Util.html_escape(I18n.t("games.show.onboarding.items.player_search.announce_hint"))
  end

  test "player search onboarding item also offers inviting players by telegram username" do
    owner = User.create!(email: "onboarding_invite_owner@example.com")
    game = Game.create!(court: courts(:one), user: owner, date: Date.current + 2.days, time: "10:00", players_count: 4)
    post session_url, params: { email: owner.email }

    get game_url(game)

    assert_response :success
    assert_select '[data-testid="onboarding-player_search"] form[action=?][method="post"]', game_invitations_path(game)
    assert_select '[data-testid="onboarding-player_search"] input[name="usernames"]', 1
  end

  test "completed onboarding checklist is hidden" do
    owner = User.create!(
      email: "onboarding_complete@example.com",
      city_name: "Madrid",
      telegram_chat_id: 123_456
    )
    game = Game.create!(
      court: courts(:one),
      user: owner,
      date: Date.current + 2.days,
      time: "10:00",
      players_count: 4,
      urgent_player_search: true
    )
    game.participations.create!(user: owner, status: "approved")
    post session_url, params: { email: owner.email }

    get game_url(game)

    assert_response :success
    assert_select '[data-testid="game-onboarding"]', 0
  end

  test "player search onboarding item is omitted for full and past games" do
    owner = User.create!(email: "onboarding_search_irrelevant@example.com")
    participant = User.create!(email: "onboarding_full_participant@example.com")
    full_game = Game.create!(court: courts(:one), user: owner, date: Date.current + 2.days, time: "10:00", players_count: 1)
    full_game.participations.create!(user: participant, status: "approved")
    past_game = Game.create!(court: courts(:one), user: owner, date: Date.current - 1.day, time: "10:00", players_count: 4)
    post session_url, params: { email: owner.email }

    get game_url(full_game)
    assert_response :success
    assert_select '[data-testid="game-onboarding"]', 1
    assert_select '[data-testid="onboarding-player_search"]', 0

    get game_url(past_game)
    assert_response :success
    assert_select '[data-testid="game-onboarding"]', 1
    assert_select '[data-testid="onboarding-player_search"]', 0
  end

  test "organizer contact is visible only to admins and never leaks to public HTML" do
    owner = User.create!(
      email: "private_organizer@example.com",
      name: "Private Organizer",
      city_name: "Yekaterinburg",
      telegram_username: "private_organizer",
      telegram_chat_id: 987_654,
      registration_source: "email"
    )
    game = Game.create!(court: courts(:one), user: owner, date: Date.current + 2.days, time: "10:00")

    get game_url(game)
    assert_response :success
    assert_select '[data-testid="game-organizer-admin"]', 0
    assert_select '[data-testid="game-onboarding"]', 0
    assert_not_includes response.body, owner.email

    other_user = User.create!(email: "organizer_contact_other@example.com")
    post session_url, params: { email: other_user.email }
    get game_url(game)
    assert_response :success
    assert_select '[data-testid="game-organizer-admin"]', 0
    assert_select '[data-testid="game-onboarding"]', 0
    assert_not_includes response.body, owner.email

    delete sign_out_url
    post session_url, params: { email: owner.email }
    get game_url(game)
    assert_response :success
    assert_select '[data-testid="game-organizer-admin"]', 0

    delete sign_out_url
    admin = User.create!(email: "organizer_contact_admin@example.com", admin: true)
    post session_url, params: { email: admin.email }
    get game_url(game)
    assert_response :success
    assert_select '[data-testid="game-organizer-admin"]', 1
    assert_includes response.body, owner.email
    assert_select "a[href=?]", "mailto:#{owner.email}"
    assert_select "a[href=?]", "https://t.me/private_organizer"
  end
  test "creating a game with a coach sends a role-specific invitation" do
    coach = User.create!(
      email: "invited-coach@example.com",
      name: "Coach",
      coach: true,
      telegram_chat_id: 91_001,
      notification_channel: "telegram"
    )
    post session_url, params: { email: "coach-game-owner@example.com" }

    calls = []
    stub_singleton(Telegram::Api, :send_with_buttons, ->(*args) { calls << args; { "ok" => true } }) do
      post games_url, params: {
        game: {
          court_id: courts(:one).id,
          date: Date.current + 1.day,
          time: "18:00",
          recurring: "1",
          with_coach: "1",
          coach_id: coach.id
        }
      }
    end

    game = Game.order(:id).last
    assert_equal coach, game.coach
    assert_equal "pending", game.coach_invitation_status
    assert_equal "game:coach_accept:#{game.id}", calls.first.third.first.first[:callback_data]
  ensure
    coach&.destroy
  end

  test "guest coach name is saved and shown on the game page" do
    owner = User.create!(email: "guest-coach-owner@example.com")
    post session_url, params: { email: owner.email }

    post games_url, params: {
      game: { court_id: courts(:one).id, date: Date.current + 1.day, time: "18:00", with_coach: "1", guest_coach_name: "Иван" }
    }

    game = Game.order(:id).last
    assert_equal "Иван", game.guest_coach_name
    assert game.training?

    get game_url(game)

    assert_includes response.body, "Иван"
  ensure
    game&.destroy
    owner&.destroy
  end

  test "selected coach can accept invitation on the game page" do
    coach = User.create!(email: "accept-coach@example.com", coach: true)
    game = Game.create!(
      court: courts(:one),
      user: users(:one),
      coach: coach,
      coach_invitation_status: "pending",
      with_coach: true,
      recurring: true,
      date: Date.current
    )
    post session_url, params: { email: coach.email }

    post accept_coach_invitation_game_url(game)

    assert_redirected_to game_path(game)
    assert game.reload.coach_accepted?
  ensure
    coach&.destroy
  end

  test "creating a training invites both selected coaches" do
    first = User.create!(email: "training-first-coach@example.com", name: "First", coach: true,
                         telegram_chat_id: 91_002, notification_channel: "telegram")
    second = User.create!(email: "training-second-coach@example.com", name: "Second", coach: true,
                          telegram_chat_id: 91_003, notification_channel: "telegram")
    post session_url, params: { email: "training-owner@example.com" }

    calls = []
    stub_singleton(Telegram::Api, :send_with_buttons, ->(*args) { calls << args; { "ok" => true } }) do
      post games_url, params: {
        game: {
          court_id: courts(:one).id,
          date: Date.current + 1.day,
          time: "18:00",
          kind: "training",
          with_coach: "1",
          coach_id: first.id,
          second_coach_id: second.id
        }
      }
    end

    game = Game.order(:id).last
    assert_equal "training", game.kind
    assert_equal [ first, second ], game.coaches
    assert_equal "pending", game.second_coach_invitation_status
    assert_equal [ first.telegram_chat_id, second.telegram_chat_id ], calls.map(&:first)
  ensure
    first&.destroy
    second&.destroy
  end

  test "the second coach can accept their own invitation on the game page" do
    first = User.create!(email: "accept-first-coach@example.com", coach: true)
    second = User.create!(email: "accept-second-coach@example.com", coach: true)
    game = Game.create!(
      court: courts(:one),
      user: users(:one),
      kind: "training",
      with_coach: true,
      coach: first,
      second_coach: second,
      recurring: true,
      date: Date.current
    )
    post session_url, params: { email: second.email }

    get game_url(game)
    assert_response :success
    assert_includes response.body, first.email
    assert_includes response.body, second.email

    post accept_coach_invitation_game_url(game)

    assert_redirected_to game_path(game)
    game.reload
    assert_equal "accepted", game.second_coach_invitation_status
    assert_equal "pending", game.coach_invitation_status
  ensure
    first&.destroy
    second&.destroy
  end

  test "switching a training back to a game drops its coaches" do
    owner = User.create!(email: "kind-switch-owner@example.com")
    coach = User.create!(email: "kind-switch-coach@example.com", coach: true)
    game = Game.create!(
      court: courts(:one),
      user: owner,
      kind: "training",
      with_coach: true,
      coach: coach,
      date: Date.current + 1.day,
      time: "18:00"
    )
    post session_url, params: { email: owner.email }

    patch game_url(game), params: {
      game: { court_id: courts(:one).id, date: game.date, time: "18:00", kind: "game", with_coach: "0" }
    }

    assert_redirected_to game_path(game)
    game.reload
    assert_equal "game", game.kind
    assert_nil game.coach_id
    assert_not game.with_coach?
  ensure
    game&.destroy
    coach&.destroy
    owner&.destroy
  end

  test "the game form offers the training kind with two coach slots" do
    post session_url, params: { email: "kind-form-user@example.com" }

    get new_game_url

    assert_response :success
    assert_select "input[type=radio][name='game[kind]'][value=game][checked=checked]"
    assert_select "input[type=radio][name='game[kind]'][value=training]"
    assert_select "select[name='game[coach_id]']"
    assert_select "select[name='game[second_coach_id]']"
  end

  test "swapping coaches between slots invites them anew" do
    owner = User.create!(email: "swap-coaches-owner@example.com")
    first = User.create!(email: "swap-first-coach@example.com", name: "First", coach: true,
                         telegram_chat_id: 91_004, notification_channel: "telegram")
    second = User.create!(email: "swap-second-coach@example.com", name: "Second", coach: true,
                          telegram_chat_id: 91_005, notification_channel: "telegram")
    game = Game.create!(
      court: courts(:one),
      user: owner,
      kind: "training",
      with_coach: true,
      coach: first,
      second_coach: second,
      date: Date.current + 1.day,
      time: "18:00"
    )
    game.update!(coach_invitation_status: "accepted", second_coach_invitation_status: "accepted")
    post session_url, params: { email: owner.email }

    calls = []
    stub_singleton(Telegram::Api, :send_with_buttons, ->(*args) { calls << args; { "ok" => true } }) do
      patch game_url(game), params: {
        game: {
          court_id: courts(:one).id,
          date: game.date,
          time: "18:00",
          kind: "training",
          with_coach: "1",
          coach_id: second.id,
          second_coach_id: first.id
        }
      }
    end

    assert_redirected_to game_path(game)
    game.reload
    assert_equal [ second, first ], game.coaches
    assert_equal "pending", game.coach_invitation_status
    assert_equal "pending", game.second_coach_invitation_status
    assert_equal [ second.telegram_chat_id, first.telegram_chat_id ], calls.map(&:first)
  ensure
    game&.destroy
    first&.destroy
    second&.destroy
    owner&.destroy
  end

  test "promoting the second coach invites them again" do
    owner = User.create!(email: "promote-coach-owner@example.com")
    first = User.create!(email: "promoted-away-coach@example.com", coach: true)
    second = User.create!(email: "promoted-coach@example.com", name: "Second", coach: true,
                          telegram_chat_id: 91_006, notification_channel: "telegram")
    game = Game.create!(
      court: courts(:one),
      user: owner,
      kind: "training",
      with_coach: true,
      coach: first,
      second_coach: second,
      date: Date.current + 1.day,
      time: "18:00"
    )
    game.update!(coach_invitation_status: "accepted", second_coach_invitation_status: "accepted")
    post session_url, params: { email: owner.email }

    calls = []
    stub_singleton(Telegram::Api, :send_with_buttons, ->(*args) { calls << args; { "ok" => true } }) do
      patch game_url(game), params: {
        game: {
          court_id: courts(:one).id,
          date: game.date,
          time: "18:00",
          kind: "training",
          with_coach: "1",
          coach_id: "",
          second_coach_id: second.id
        }
      }
    end

    game.reload
    assert_equal [ second ], game.coaches
    assert_equal "pending", game.coach_invitation_status
    assert_equal [ second.telegram_chat_id ], calls.map(&:first)
  ensure
    game&.destroy
    first&.destroy
    second&.destroy
    owner&.destroy
  end

  test "creating a training saves the picked blocks and adds the new one to the library" do
    post session_url, params: { email: "plan-owner@example.com" }
    owner = User.find_by!(email: "plan-owner@example.com")
    owner.update!(coach: true)
    warmup = owner.training_blocks.create!(title: "Разминка")

    post games_url, params: {
      game: {
        court_id: courts(:one).id,
        date: Date.current + 1.day,
        time: "18:00",
        kind: "training",
        training_block_ids: [ "", warmup.id.to_s ],
        new_training_blocks: { "0" => { title: "Подача", duration_minutes: "20", description: "Из-за головы" } }
      }
    }

    game = Game.order(:id).last

    assert_redirected_to game_path(game)
    assert_equal [ "Разминка", "Подача" ], game.training_blocks.map(&:title)
    assert_equal [ "Подача", "Разминка" ], owner.training_blocks.ordered.map(&:title)
    assert_equal 20, owner.training_blocks.find_by(title: "Подача").duration_minutes
  ensure
    game&.destroy
    owner&.destroy
  end

  # Видео к упражнению добавляют прямо из формы игры, а на странице игры оно
  # показывается ссылкой с именем хостера.
  test "a new block from the game form keeps its video and the game page links to it" do
    post session_url, params: { email: "plan-video-owner@example.com" }
    owner = User.find_by!(email: "plan-video-owner@example.com")

    post games_url, params: {
      game: {
        court_id: courts(:one).id,
        date: Date.current + 1.day,
        time: "18:00",
        kind: "training",
        training_block_ids: [ "" ],
        new_training_blocks: { "0" => { title: "Подача", video_url: "https://youtu.be/dQw4w9WgXcQ" } }
      }
    }

    game = Game.order(:id).last
    assert_equal "https://youtu.be/dQw4w9WgXcQ", owner.training_blocks.find_by(title: "Подача").video_url

    get game_path(game)

    assert_select "a[data-testid=?][href=?]", "training-block-video", "https://youtu.be/dQw4w9WgXcQ", text: /YouTube/
  ensure
    game&.destroy
    owner&.destroy
  end

  test "a new block with a link to a non-video site is rejected with the form re-rendered" do
    post session_url, params: { email: "plan-video-bad-owner@example.com" }

    assert_no_difference("Game.count") do
      post games_url, params: {
        game: {
          court_id: courts(:one).id,
          date: Date.current + 1.day,
          time: "18:00",
          kind: "training",
          training_block_ids: [ "" ],
          new_training_blocks: { "0" => { title: "Подача", video_url: "https://example.com/video" } }
        }
      }
    end

    assert_response :unprocessable_entity
    assert_select "input[name=?][value=?]", "game[new_training_blocks][0][video_url]", "https://example.com/video"
  end

  test "a block from someone else's library never lands in the plan" do
    post session_url, params: { email: "plan-stranger-owner@example.com" }
    owner = User.find_by!(email: "plan-stranger-owner@example.com")
    stranger = User.create!(email: "plan-stranger@example.com", coach: true)
    foreign_block = stranger.training_blocks.create!(title: "Чужой блок")

    post games_url, params: {
      game: {
        court_id: courts(:one).id,
        date: Date.current + 1.day,
        time: "18:00",
        kind: "training",
        training_block_ids: [ foreign_block.id.to_s ]
      }
    }

    game = Game.order(:id).last

    assert_redirected_to game_path(game)
    assert_empty game.training_blocks
  ensure
    game&.destroy
    stranger&.destroy
    owner&.destroy
  end

  test "the training constructor lists the blocks of the assigned coach" do
    post session_url, params: { email: "plan-form-owner@example.com" }
    owner = User.find_by!(email: "plan-form-owner@example.com")
    coach = User.create!(email: "plan-form-coach@example.com", name: "Coach", coach: true)
    block = coach.training_blocks.create!(title: "Работа у сетки")
    game = Game.create!(court: courts(:one), user: owner, date: Date.current + 1.day, time: "18:00",
                        kind: "training", with_coach: true, coach: coach)

    get edit_game_url(game)

    assert_response :success
    assert_select "input[type=checkbox][name='game[training_block_ids][]'][value=?]", block.id.to_s
    # По этому id перезагрузка библиотеки узнаёт, чей план не надо терять.
    assert_select "[data-training-plan-game-id-value=?]", game.id.to_s
    assert_includes response.body, "Работа у сетки"
  ensure
    game&.destroy
    coach&.destroy
    owner&.destroy
  end

  test "switching a training back to a game clears its plan" do
    post session_url, params: { email: "plan-switch-owner@example.com" }
    owner = User.find_by!(email: "plan-switch-owner@example.com")
    owner.update!(coach: true)
    block = owner.training_blocks.create!(title: "Разминка")
    game = Game.create!(court: courts(:one), user: owner, date: Date.current + 1.day, time: "18:00", kind: "training")
    game.replace_training_plan!([ block.id ])

    patch game_url(game), params: {
      game: {
        court_id: courts(:one).id,
        date: game.date,
        time: "18:00",
        kind: "game",
        training_block_ids: [ "" ]
      }
    }

    assert_redirected_to game_path(game)
    assert_empty game.reload.training_blocks
    assert_equal 1, owner.training_blocks.count
  ensure
    game&.destroy
    owner&.destroy
  end

  test "the game page lists the training plan in the picked order" do
    post session_url, params: { email: "plan-show-owner@example.com" }
    owner = User.find_by!(email: "plan-show-owner@example.com")
    owner.update!(coach: true)
    warmup = owner.training_blocks.create!(title: "Разминка", duration_minutes: 10)
    serve = owner.training_blocks.create!(title: "Подача")
    game = Game.create!(court: courts(:one), user: owner, date: Date.current + 1.day, time: "18:00", kind: "training")
    game.replace_training_plan!([ serve.id, warmup.id ])

    get game_url(game)

    assert_response :success
    assert_select "[data-testid=training-plan] li", 2
    assert_match(/Подача.*Разминка/m, response.body)
  ensure
    game&.destroy
    owner&.destroy
  end

  test "a block with a court diagram shows it on the game page" do
    post session_url, params: { email: "plan-diagram-owner@example.com" }
    owner = User.find_by!(email: "plan-diagram-owner@example.com")
    owner.update!(coach: true)
    block = owner.training_blocks.create!(
      title: "Подача с выходом",
      diagram: { frames: [ { items: [ { kind: "player", label: "A", x: 50, y: 150 } ] } ] }.to_json
    )
    game = Game.create!(court: courts(:one), user: owner, date: Date.current + 1.day, time: "18:00", kind: "training")
    game.replace_training_plan!([ block.id ])

    get game_url(game)

    assert_response :success
    assert_select "[data-testid=training-plan] [data-controller=court-diagram]", 1
  ensure
    game&.destroy
    owner&.destroy
  end

  test "an invalid inline block stops the save and comes back filled in" do
    post session_url, params: { email: "plan-invalid-owner@example.com" }
    owner = User.find_by!(email: "plan-invalid-owner@example.com")

    assert_no_difference [ -> { Game.count }, -> { TrainingBlock.count } ] do
      post games_url, params: {
        game: {
          court_id: courts(:one).id,
          date: Date.current + 1.day,
          time: "18:00",
          kind: "training",
          training_block_ids: [ "" ],
          new_training_blocks: { "0" => { title: "Подача", duration_minutes: "900", description: "" } }
        }
      }
    end

    assert_response :unprocessable_entity
    assert_select "input[name=?][value=?]", "game[new_training_blocks][0][title]", "Подача"
    assert_select "input[name=?][value=?]", "game[new_training_blocks][0][duration_minutes]", "900"
    assert_includes response.body, "Duration minutes"
  ensure
    owner&.destroy
  end

  test "an empty inline row is not treated as a block" do
    post session_url, params: { email: "plan-empty-row-owner@example.com" }
    owner = User.find_by!(email: "plan-empty-row-owner@example.com")

    post games_url, params: {
      game: {
        court_id: courts(:one).id,
        date: Date.current + 1.day,
        time: "18:00",
        kind: "training",
        training_block_ids: [ "" ],
        new_training_blocks: { "0" => { title: "", duration_minutes: "", description: "" } }
      }
    }

    game = Game.order(:id).last

    assert_redirected_to game_path(game)
    assert_equal 0, owner.training_blocks.count
  ensure
    game&.destroy
    owner&.destroy
  end

  test "two inline rows with one title become a single block" do
    post session_url, params: { email: "plan-dup-owner@example.com" }
    owner = User.find_by!(email: "plan-dup-owner@example.com")

    post games_url, params: {
      game: {
        court_id: courts(:one).id,
        date: Date.current + 1.day,
        time: "18:00",
        kind: "training",
        training_block_ids: [ "" ],
        new_training_blocks: {
          "0" => { title: "Подача", duration_minutes: "20" },
          "1" => { title: "подача", duration_minutes: "30" }
        }
      }
    }

    game = Game.order(:id).last

    assert_redirected_to game_path(game)
    assert_equal 1, owner.training_blocks.count
    assert_equal [ "Подача" ], game.training_blocks.map(&:title)
  ensure
    game&.destroy
    owner&.destroy
  end

  test "the library fragment answers with the blocks of the picked coaches" do
    post session_url, params: { email: "fragment-owner@example.com" }
    owner = User.find_by!(email: "fragment-owner@example.com")
    coach = User.create!(email: "fragment-coach@example.com", coach: true)
    stranger = User.create!(email: "fragment-stranger@example.com", coach: true)
    coach.training_blocks.create!(title: "Работа у сетки")
    stranger.training_blocks.create!(title: "Чужой блок")

    get training_plan_fragment_games_url, params: { coach_ids: [ coach.id ] }

    assert_response :success
    assert_includes response.body, "Работа у сетки"
    assert_not_includes response.body, "Чужой блок"
  ensure
    coach&.destroy
    stranger&.destroy
    owner&.destroy
  end

  test "the library lists the blocks of the plan first and in its order" do
    post session_url, params: { email: "plan-order-form-owner@example.com" }
    owner = User.find_by!(email: "plan-order-form-owner@example.com")
    owner.update!(coach: true)
    # По алфавиту это «Заминка, Подача, Разминка» — план должен победить.
    cooldown = owner.training_blocks.create!(title: "Заминка")
    serve = owner.training_blocks.create!(title: "Подача")
    warmup = owner.training_blocks.create!(title: "Разминка")
    game = Game.create!(court: courts(:one), user: owner, date: Date.current + 1.day, time: "18:00", kind: "training")
    game.replace_training_plan!([ warmup.id, serve.id ])

    get edit_game_url(game)

    assert_response :success
    checkbox_ids = css_select("input[name='game[training_block_ids][]'][type=checkbox]").map { |input| input["value"].to_i }
    assert_equal [ warmup.id, serve.id, cooldown.id ], checkbox_ids
  ensure
    game&.destroy
    owner&.destroy
  end

  test "a shared block joins the plan even when no coach is picked" do
    post session_url, params: { email: "plan-shared-owner@example.com" }
    owner = User.find_by!(email: "plan-shared-owner@example.com")
    stranger = User.create!(email: "plan-shared-author@example.com", coach: true)
    shared_block = stranger.training_blocks.create!(title: "Общая разминка", shared: true)

    get new_game_url

    assert_response :success
    assert_select "input[type=checkbox][name='game[training_block_ids][]'][value=?]", shared_block.id.to_s

    post games_url, params: {
      game: {
        court_id: courts(:one).id,
        date: Date.current + 1.day,
        time: "18:00",
        kind: "training",
        training_block_ids: [ shared_block.id.to_s ]
      }
    }

    game = Game.order(:id).last

    assert_redirected_to game_path(game)
    assert_equal [ shared_block ], game.training_blocks.to_a
  ensure
    game&.destroy
    stranger&.destroy
    owner&.destroy
  end

  test "a new block from the game form can be sent to the shared library" do
    post session_url, params: { email: "plan-share-new@example.com" }
    owner = User.find_by!(email: "plan-share-new@example.com")
    owner.update!(coach: true)

    post games_url, params: {
      game: {
        court_id: courts(:one).id,
        date: Date.current + 1.day,
        time: "18:00",
        kind: "training",
        training_block_ids: [ "" ],
        new_training_blocks: { "0" => { title: "Общая подача", shared: "1" } }
      }
    }

    game = Game.order(:id).last

    assert_redirected_to game_path(game)
    assert_predicate owner.training_blocks.sole, :shared?
    assert_equal [ "Общая подача" ], game.training_blocks.map(&:title)
  ensure
    game&.destroy
    owner&.destroy
  end

  test "a block that stopped being shared stays in the plan it is already in" do
    post session_url, params: { email: "plan-unshared-owner@example.com" }
    owner = User.find_by!(email: "plan-unshared-owner@example.com")
    stranger = User.create!(email: "plan-unshared-author@example.com", coach: true)
    shared_block = stranger.training_blocks.create!(title: "Общая разминка", shared: true)
    game = Game.create!(court: courts(:one), user: owner, date: Date.current + 1.day, time: "18:00", kind: "training")
    game.replace_training_plan!([ shared_block.id ])
    shared_block.update!(shared: false)

    patch game_url(game), params: {
      game: {
        court_id: courts(:one).id,
        date: game.date,
        time: "18:00",
        kind: "training",
        training_block_ids: [ shared_block.id.to_s ]
      }
    }

    assert_redirected_to game_path(game)
    assert_equal [ shared_block ], game.reload.training_blocks.to_a
  ensure
    game&.destroy
    stranger&.destroy
    owner&.destroy
  end

  test "the library fragment keeps the blocks of the edited plan when the coach changes" do
    post session_url, params: { email: "fragment-plan-owner@example.com" }
    owner = User.find_by!(email: "fragment-plan-owner@example.com")
    coach = User.create!(email: "fragment-plan-coach@example.com", name: "Coach", coach: true)
    block = coach.training_blocks.create!(title: "Работа у сетки")
    game = Game.create!(court: courts(:one), user: owner, date: Date.current + 1.day, time: "18:00",
                        kind: "training", with_coach: true, coach: coach)
    game.replace_training_plan!([ block.id ])

    # Тренера в запросе нет — так выглядит библиотека сразу после смены тренера.
    get training_plan_fragment_games_url, params: { game_id: game.id, training_block_ids: [ block.id ] }

    assert_response :success
    assert_includes response.body, "Работа у сетки"
  ensure
    game&.destroy
    coach&.destroy
    owner&.destroy
  end

  test "the library fragment ignores the plan of someone else's game" do
    post session_url, params: { email: "fragment-thief@example.com" }
    thief = User.find_by!(email: "fragment-thief@example.com")
    stranger = User.create!(email: "fragment-victim@example.com", coach: true)
    block = stranger.training_blocks.create!(title: "Чужой блок")
    game = Game.create!(court: courts(:one), user: stranger, date: Date.current + 1.day, time: "18:00", kind: "training")
    game.replace_training_plan!([ block.id ])

    get training_plan_fragment_games_url, params: { game_id: game.id, training_block_ids: [ block.id ] }

    assert_response :success
    assert_not_includes response.body, "Чужой блок"
  ensure
    game&.destroy
    stranger&.destroy
    thief&.destroy
  end

  test "new game form cancel button links to root path" do
    post session_url, params: { email: "cancel_button_new_game@example.com" }
    get new_game_url

    assert_response :success
    assert_select "a[href=?]", root_path, text: I18n.t("common.cancel")
  end

  test "edit game form cancel button links to game path" do
    owner = User.create!(email: "cancel_button_edit_game@example.com")
    game = Game.create!(court: courts(:one), user: owner, date: Date.current + 1.day, time: "10:00")
    post session_url, params: { email: owner.email }

    get edit_game_url(game)

    assert_response :success
    assert_select "a[href=?]", game_path(game), text: I18n.t("common.cancel")
  ensure
    game&.destroy
    owner&.destroy
  end

  test "game card and show page expose court city, heading link, and semantic time elements" do
    owner = User.create!(email: "llm_visibility_game@example.com")
    court = Court.create!(name: "Central Arena", city_name: "Belgrade", moderation_status: "approved", approved_at: Time.current)
    game_date = Date.current + 2.days
    game = Game.create!(court: court, user: owner, date: game_date, time: "19:30")

    get root_url
    assert_response :success
    assert_select "h3 a[href=?]", game_path(game), text: "Central Arena"
    assert_select "p", text: "Belgrade"
    assert_select "time[datetime=?]", game_date.iso8601
    assert_select "time[datetime='19:30']"

    get game_url(game)
    assert_response :success
    assert_select "#game-details a[href=?]", court_path(court), text: "Central Arena"
    assert_select "#game-details", text: /Belgrade/
    assert_select "#game-details time[datetime=?]", game_date.iso8601
    assert_select "#game-details time[datetime='19:30']"
    assert_select "head link[rel='alternate'][type='application/json'][href=?]", api_v1_game_url(game)

    # Pending moderation courts should not expose public JSON API discovery link
    pending_court = Court.create!(name: "Pending Arena", moderation_status: "pending")
    pending_game = Game.create!(court: pending_court, user: owner, date: game_date, time: "20:00")
    get game_url(pending_game)
    assert_response :success
    assert_select "head link[rel='alternate'][type='application/json']", count: 0
  ensure
    pending_game&.destroy
    pending_court&.destroy
    game&.destroy
    court&.destroy
    owner&.destroy
  end
end
