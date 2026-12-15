require "test_helper"

class PlayRequestsControllerTest < ActionDispatch::IntegrationTest
  SOURCE = "https://www.threads.com/@player/post/abc123"

  setup do
    @publisher = User.create!(email: "threads-publisher@example.com", name: "Publisher")
    @respondent = User.create!(email: "threads-coach@example.com", name: "Coach")
  end

  test "a screenshot and embed produce an editable coach request without publishing it" do
    sign_in_as(@publisher)
    Tempfile.create([ "threads", ".png" ]) do |image|
      image.binmode
      image.write("\x89PNG\r\n\x1A\n".b)
      image.flush
      upload = Rack::Test::UploadedFile.new(image.path, "image/png")
      extractor = Object.new
      extractor.define_singleton_method(:call) do |message:, screenshot:|
        raise "Missing image or embed" unless screenshot && message.include?(SOURCE)

        { kind: "coach", city: "Moscow", sport: "Tennis", description: "Looking for lessons" }
      end

      assert_no_difference("PlayRequest.count") do
        stub_singleton(Ai::ThreadsPostDraft, :new, -> { extractor }) do
          post ai_chat_path, params: {
            message: %(<blockquote data-text-post-permalink="#{SOURCE}">View on Threads</blockquote>),
            screenshot: upload
          }, headers: { "Accept" => "application/json" }
        end
      end

      assert_response :success
      draft = Nokogiri::HTML.fragment(response.parsed_body.fetch("draft_html"))
      assert_equal "coach", draft.at_css("option[selected]")["value"]
      assert_equal SOURCE, draft.at_css("input[name='play_request[source_url]']")["value"]
      assert_nil draft.at_css("script")
    end
  end

  test "slot request is shown on the home page and can be responded to" do
    request = PlayRequest.create!(
      user: @publisher, kind: "slot", sport: "Tennis", city: "Moscow",
      description: "Two slots today at Playpark", source_url: SOURCE, published_at: Time.current
    )
    get root_path
    assert_includes response.body, "Offering a court slot"
    sign_in_as(@respondent)
    post respond_play_request_path(request), params: { play_request_response: { message: "I take 19:00" } }
    assert_redirected_to play_request_path(request)
    assert_equal 1, request.responses.count
  end

  test "equipment and coaching requests are shown on the home page" do
    PlayRequest.create!(
      user: @publisher, kind: "equipment", sport: "Tennis", city: "Moscow",
      description: "Selling Wilson Blade 98", source_url: "#{SOURCE}1", published_at: Time.current
    )
    PlayRequest.create!(
      user: @publisher, kind: "coaching", sport: "Tennis", city: "Moscow",
      description: "Coach looking for students", source_url: "#{SOURCE}2", published_at: Time.current
    )
    get root_path
    assert_includes response.body, "Selling equipment"
    assert_includes response.body, "Offering coaching"
  end

  test "Threads scripts are isolated from private responses" do
    request = PlayRequest.create!(
      user: @publisher, kind: "partner", sport: "Tennis", city: "Moscow",
      description: "Play?", source_url: SOURCE, published_at: Time.current
    )
    request.responses.create!(user: @respondent, message: "Private response for the publisher")
    sign_in_as(@publisher)
    get play_request_path(request)
    assert_response :success
    page = Nokogiri::HTML(response.body)
    frame = page.at_css("iframe[sandbox]")
    assert frame
    assert_equal "#{SOURCE}/embed/", frame["src"]
    assert_includes frame["sandbox"].split, "allow-scripts"
    assert_not_includes frame["sandbox"].split, "allow-same-origin"
    assert_equal "no-referrer", frame["referrerpolicy"]
    assert_nil frame["srcdoc"]
    assert_empty page.css("script[src='https://www.threads.com/embed.js']")
    assert_includes page.at_css("#respond").text, "Private response for the publisher"
    assert page.at_css("a[href='#{root_path}']"), "expected a link back to the home page"
  end

  test "short share links have an original link without a broken embed" do
    source = "https://www.threads.com/share/D9fjScpyC"
    request = PlayRequest.create!(attributes(kind: "partner").merge(user: @publisher, source_url: source, published_at: Time.current))

    get play_request_path(request)
    assert_response :success
    assert_select "a[href='#{source}']", "Post on Threads"
    assert_select "iframe[src*='threads.com']", count: 0
  end

  test "a Threads post permalink takes precedence over a short share link" do
    permalink = "https://www.threads.com/t/abc123"
    assert_equal permalink, PlayRequest.source_from("https://www.threads.com/share/D9fjScpyC #{permalink}")
    assert_equal "#{permalink}/embed/", PlayRequest.threads_embed_url(permalink)
    assert_nil PlayRequest.threads_embed_url("https://example.com/t/abc123")
  end

  test "a short link starts a draft and a second message keeps that source" do
    sign_in_as(@publisher)
    source = "https://www.threads.com/share/D9fjScpyC"
    post ai_chat_path, params: { message: source }, as: :json
    assert_response :success
    assert_equal source, response.parsed_body["source_url"]
    assert_equal true, response.parsed_body["needs_details"]

    extractor = Object.new
    extractor.define_singleton_method(:call) { |**| { kind: "partner", city: "Ubud", sport: "Tennis" } }
    stub_singleton(Ai::ThreadsPostDraft, :new, -> { extractor }) do
      post ai_chat_path, params: { message: "Looking for a partner in Ubud", import_post: "1", draft_source_url: source }, as: :json
    end
    assert_response :success
    assert_equal source, response.parsed_body["source_url"]
    assert_equal false, response.parsed_body["needs_details"]
  end

  test "published coach request is visible on the home page and receives a private response" do
    sign_in_as(@publisher)
    post play_requests_path, params: { play_request: attributes(kind: "coach") }
    request = PlayRequest.find_by!(user: @publisher, source_url: SOURCE)
    assert_redirected_to play_request_path(request)

    get root_path
    assert_select "#play-requests a[href='#{SOURCE}']", "Post on Threads"
    assert_select "#play-requests a[href='#{play_request_path(request)}']", "Looking for a coach"

    sign_in_as(@respondent)
    assert_enqueued_jobs 1, only: NotifyPlayRequestResponseJob do
      2.times do
        post respond_play_request_path(request), params: { play_request_response: { message: "I teach on weekends" } }
        assert_redirected_to play_request_path(request)
      end
    end
    assert_equal 1, request.responses.count
    get play_request_path(request)
    assert_includes response.body, "Your response was sent"
    assert_not_includes response.body, "I teach on weekends"

    sign_in_as(@publisher)
    get play_request_path(request)
    assert_includes response.body, "I teach on weekends"
    patch close_play_request_path(request)
    assert_redirected_to play_request_path(request)
    get root_path
    assert_select "#play-requests", count: 0
  end

  test "a Threads card disappears 24 hours after publication" do
    freeze_time do
      request = PlayRequest.create!(attributes(kind: "partner").merge(
        user: @publisher, created_at: 2.days.ago, published_at: 24.hours.ago + 1.second
      ))

      get root_path
      assert_select "#play-requests a[href='#{play_request_path(request)}']"

      travel 1.second

      get root_path
      assert_select "#play-requests a[href='#{play_request_path(request)}']", count: 0
      get play_request_path(request)
      assert_response :not_found
    end
  end

  test "purging expired Threads cards removes responses and preserves the converted game" do
    freeze_time do
      game = Game.create!(user: @publisher, court: courts(:one), date: Date.tomorrow,
                          time: "18:00", comment: "Available on weekends")
      attrs = attributes(kind: "partner").merge(user: @publisher)
      expired = PlayRequest.create!(attrs.merge(published_at: 24.hours.ago, closed_at: 1.hour.ago, game: game))
      response = expired.responses.create!(user: @respondent, message: "Can play")
      expired_draft = PlayRequest.create!(attrs.merge(source_url: "#{SOURCE}-draft", created_at: 24.hours.ago))
      active = PlayRequest.create!(attrs.merge(source_url: "#{SOURCE}-active", published_at: 24.hours.ago + 1.second))

      assert_difference("PlayRequest.count", -2) { PlayRequest.purge_expired }
      assert_not PlayRequestResponse.exists?(response.id)
      assert_not PlayRequest.exists?(expired.id)
      assert_not PlayRequest.exists?(expired_draft.id)
      assert PlayRequest.exists?(active.id)

      get game_path(game)
      assert_response :success
      assert_select "[data-testid='game-comment']", text: /Available on weekends/
    end
  end

  test "an expired Threads post can be published again before cleanup runs" do
    expired = PlayRequest.create!(attributes(kind: "partner").merge(user: @publisher, published_at: 24.hours.ago))

    sign_in_as(@publisher)
    post play_requests_path, params: { play_request: attributes(kind: "partner") }

    request = PlayRequest.find_by!(user: @publisher, source_url: SOURCE)
    assert_redirected_to play_request_path(request)
    assert_not_equal expired.id, request.id
    assert request.open?
  end

  test "a published partner request points to the game created from it" do
    sign_in_as(@publisher)
    post play_requests_path, params: { play_request: attributes(kind: "partner") }
    request = PlayRequest.find_by!(user: @publisher, source_url: SOURCE)
    get new_game_path(play_request_id: request.id)
    assert_response :success
    assert_select "input[name='play_request_id'][value='#{request.id}']"
    assert_select "input[name='game[urgent_player_search]'][checked]"

    post games_path, params: { play_request_id: request.id, game: { date: Date.tomorrow } }
    assert_response :unprocessable_entity
    assert request.reload.open?

    assert_difference("Game.count", 1) do
      2.times do
        post games_path, params: {
          play_request_id: request.id,
          game: { date: Date.tomorrow, time: "18:00", court_id: courts(:one).id, urgent_player_search: "1" }
        }
        assert_redirected_to game_path(request.reload.game)
      end
    end
    assert_not request.open?
    get play_request_path(request)
    assert_select "a[href='#{game_path(request.game)}']", "View game"
    get game_path(request.game)
    assert_select "[data-testid='game-comment'] a[href='#{SOURCE}']"
  end

  test "choosing to create a game keeps the source private until the game is saved" do
    sign_in_as(@publisher)
    post play_requests_path, params: { play_request: attributes(kind: "partner"), intent: "game" }
    request = PlayRequest.find_by!(user: @publisher, source_url: SOURCE)
    assert_redirected_to new_game_path(play_request_id: request.id)
    assert_nil request.published_at

    sign_in_as(@respondent)
    get play_request_path(request)
    assert_response :not_found
    get new_game_path(play_request_id: request.id)
    assert_response :not_found
  end

  test "homepage requests follow the city and sport filters" do
    moscow = PlayRequest.create!(attributes(kind: "coach").merge(user: @publisher, published_at: Time.current))
    ubud = PlayRequest.create!(attributes(kind: "court").merge(user: @respondent, city: "Ubud", published_at: Time.current))
    get root_path(city: "Moscow")
    follow_redirect! if response.redirect?
    assert_select "#play-requests a[href='#{play_request_path(moscow)}']"
    assert_select "#play-requests a[href='#{play_request_path(ubud)}']", count: 0

    get root_path(sport: "Padel")
    assert_select "#play-requests", count: 0

    closed = PlayRequest.create!(attributes(kind: "court").merge(user: @respondent, city: "ClosedCity", source_url: "#{SOURCE}closed", published_at: Time.current, closed_at: Time.current))
    empty_court = Court.create!(name: "Empty Court", moderation_status: "approved", city_name: "EmptyCourtCity")

    get root_path
    assert_select "select[name='city'] option", text: "Ubud"
    assert_select "select[name='city'] option", text: "ClosedCity", count: 0
    assert_select "select[name='city'] option", text: "EmptyCourtCity", count: 0
    filters = JSON.parse(Nokogiri::HTML(response.body).at_css("[data-location-filters-country-cities-value]")["data-location-filters-country-cities-value"])
    assert_includes filters[""], "Ubud"
    assert_not_includes filters[""], "ClosedCity"
    assert_not_includes filters[""], "EmptyCourtCity"

    get root_path(country: "JP")
    follow_redirect! if response.redirect?
    assert_select "#play-requests", count: 0
  ensure
    empty_court&.destroy
    closed&.destroy
  end

  test "a new Cyrillic city can be filtered both before and after approval" do
    sign_in_as(@publisher)
    notified = []

    stub_singleton(Telegram::AdminNotifier, :notify_new_city, ->(req, base_url:) { notified << [ req.city, base_url ] }) do
      post play_requests_path, params: {
        play_request: attributes(kind: "partner").merge(city: "Тестоград", source_url: "#{SOURCE}newcity")
      }
    end

    req = PlayRequest.find_by!(city: "Тестоград")
    assert_redirected_to play_request_path(req)
    assert req.open?
    assert_equal [ [ "Тестоград", "http://www.example.com" ] ], notified
    assert_nil req.city_id

    get root_path(city: "Тестоград")
    assert_response :success
    assert_select "select[name='city'] option[selected]", text: "Тестоград"
    assert_select "#play-requests a[href='#{play_request_path(req)}']"

    # Non-admin does not see approve box and cannot approve
    get play_request_path(req)
    assert_select "[data-testid='approve-city-box']", count: 0
    post approve_city_play_request_path(req), params: { country_code: "RU" }
    assert_response :forbidden

    # Admin sees approve box and approves the city
    admin = User.create!(email: "city-admin@example.com", name: "Admin", admin: true)
    sign_in_as(admin)
    get play_request_path(req)
    assert_select "[data-testid='approve-city-box']"

    assert_difference("City.count", 1) do
      post approve_city_play_request_path(req), params: { country_code: "RU" }
    end
    assert_redirected_to play_request_path(req)
    approved = req.reload.city_record
    assert_equal "RU", approved.country_code
    assert_equal "Тестоград", approved.name

    assert_no_difference("City.count") do
      post approve_city_play_request_path(req), params: { country_code: "GB" }
    end
    assert_equal approved, req.reload.city_record

    get play_request_path(req)
    assert_select "[data-testid='approve-city-box']", count: 0

    get root_path(city: "Тестоград")
    assert_response :moved_permanently
    follow_redirect!
    assert_response :success
    assert_select "select[name='country'] option", text: "Russia"
    assert_select "select[name='city'] option[selected]", text: "Тестоград"
    assert_select "#play-requests a[href='#{play_request_path(req)}']"
  end

  test "approving a location saves its region and coordinates" do
    request = PlayRequest.create!(attributes(kind: "partner").merge(user: @publisher, city: "Canggu", published_at: Time.current))
    admin = User.create!(email: "location-admin@example.com", name: "Admin", admin: true)
    sign_in_as(admin)

    get play_request_path(request)
    assert_select "select[name='country_code'] option[value='BT']", text: "Bhutan"
    assert_select "select[name='country_code'] option[value='ID']", text: "Indonesia"

    geography = { country_code: "ID", region: " Bali ", latitude: "-8.6399", longitude: "115.1436" }
    [ { longitude: "" }, { latitude: "115.1436" }, { longitude: "invalid" } ].each do |invalid|
      assert_no_difference "City.count" do
        post approve_city_play_request_path(request), params: geography.merge(invalid)
      end
      assert_response :unprocessable_entity
      assert_select "input[name='region'][value=' Bali ']"
    end
    assert_nil request.reload.city_id

    assert_difference "City.count", 1 do
      post approve_city_play_request_path(request), params: geography
    end
    city = request.reload.city_record
    assert_equal [ "ID", "Bali", BigDecimal("-8.6399"), BigDecimal("115.1436") ],
                 city.values_at(:country_code, :region, :latitude, :longitude)

    follow_redirect!
    assert_select "header p", text: /Canggu, Bali · Indonesia/
  end

  test "publishing with selected_city_id uses canonical city name and skips admin notification" do
    city = City.create!(name: "Sankt-Peterburg", country_code: "RU", population: 5_000_000)
    sign_in_as(@publisher)

    stub_singleton(Telegram::AdminNotifier, :notify_new_city, ->(*, **) { raise "should not notify for known city" }) do
      post play_requests_path, params: {
        selected_city_id: city.id,
        play_request: attributes(kind: "partner").merge(city: "Saint Petersburg", source_url: "#{SOURCE}knowncity")
      }
    end

    req = PlayRequest.find_by!(source_url: "#{SOURCE}knowncity")
    assert_equal city.canonical_name, req.city
    assert_equal city, req.city_record
  ensure
    city&.destroy
  end

  test "manually entered Moscow uses the catalog and never asks for approval" do
    city = City.create!(name: "Moscow", country_code: "RU", population: 12_000_000)
    sign_in_as(@publisher)

    stub_singleton(Telegram::AdminNotifier, :notify_new_city, ->(*, **) { flunk "known city was sent for approval" }) do
      [ "moscow", "Москва" ].each_with_index do |spelling, index|
        post play_requests_path, params: { play_request: attributes(kind: "partner").merge(city: spelling, source_url: "#{SOURCE}moscow#{index}") }
        assert_response :see_other
      end
    end

    requests = PlayRequest.where(user: @publisher).to_a
    assert_equal [ [ "Moscow", city.id ] ] * 2, requests.map { |request| [ request.city, request.city_id ] }

    get games_browse_path(country_slug: "russia", city_slug: "moscow")
    assert_response :success
    requests.each do |request|
      assert_select "#play-requests a[href='#{play_request_path(request)}']"
    end
  end

  test "picker selection keeps namesake cities in their own countries" do
    canada = City.create!(name: "London", country_code: "CA", population: 100_000)
    united_kingdom = City.create!(name: "London", country_code: "GB", population: 9_000_000)
    sign_in_as(@publisher)

    [ canada, united_kingdom ].each do |city|
      post play_requests_path, params: {
        selected_city_id: city.id,
        play_request: attributes(kind: "partner").merge(city: "London", source_url: "#{SOURCE}#{city.country_code}")
      }
      assert_response :see_other
    end

    canadian = PlayRequest.find_by!(city_id: canada.id)
    british = PlayRequest.find_by!(city_id: united_kingdom.id)
    get root_path
    filters = JSON.parse(Nokogiri::HTML(response.body).at_css("[data-location-filters-country-cities-value]")["data-location-filters-country-cities-value"])
    assert_includes filters.fetch("CA"), "London"
    assert_includes filters.fetch("GB"), "London"

    get games_browse_path(country_slug: "canada", city_slug: "london")
    assert_response :success
    assert_select "#play-requests a[href='#{play_request_path(canadian)}']"
    assert_select "#play-requests a[href='#{play_request_path(british)}']", count: 0

    get games_browse_path(country_slug: "united-kingdom")
    assert_response :success
    assert_select "#play-requests a[href='#{play_request_path(british)}']"
    assert_select "#play-requests a[href='#{play_request_path(canadian)}']", count: 0
  end

  test "a draft keeps its selected namesake after validation and picks the matching court" do
    canada = City.create!(name: "London", country_code: "CA", population: 100_000)
    united_kingdom = City.create!(name: "London", country_code: "GB", population: 9_000_000)
    canadian_court = Court.create!(name: "Central Court", city: canada, city_name: "London", country_code: "CA", moderation_status: "approved")
    Court.create!(name: "Central Court", city: united_kingdom, city_name: "London", country_code: "GB", moderation_status: "approved")
    sign_in_as(@publisher)
    draft_attrs = attributes(kind: "partner").merge(city: "London", court_name: "Central Court")

    post play_requests_path, params: { selected_city_id: canada.id, play_request: draft_attrs.merge(description: "") }
    assert_response :unprocessable_entity
    assert_select "input[name='selected_city_id'][value='#{canada.id}']"

    post play_requests_path, params: { selected_city_id: canada.id, play_request: draft_attrs, intent: "game" }
    draft = PlayRequest.find_by!(source_url: SOURCE)
    assert_redirected_to new_game_path(play_request_id: draft.id)
    follow_redirect!
    assert_equal canadian_court, assigns(:game).court
    assert assigns(:game).urgent_player_search?
  end

  test "shows prominent link to reply directly to the original Threads author for visitors" do
    request = PlayRequest.create!(
      user: @publisher, kind: "partner", sport: "Tennis", city: "Yekaterinburg",
      description: "Looking for a hitting partner", source_url: SOURCE, published_at: Time.current
    )

    get play_request_path(request)
    assert_response :success
    assert_select "[data-testid='reply-to-author-box'] a[href='#{SOURCE}']", /Reply to author on Threads/

    sign_in_as(@publisher)
    get play_request_path(request)
    assert_response :success
    assert_select "[data-testid='reply-to-author-box']", count: 0
  end

  private

  def sign_in_as(user)
    post session_path, params: { email: user.email }
  end

  def attributes(kind:)
    { kind: kind, city: "Moscow", sport: "Tennis", description: "Available on weekends", source_url: "#{SOURCE}?x=1" }
  end
end
