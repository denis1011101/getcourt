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

  test "request page embeds the Threads post built from the stored link only" do
    request = PlayRequest.create!(
      user: @publisher, kind: "partner", sport: "Tennis", city: "Moscow",
      description: "Play?", source_url: SOURCE, published_at: Time.current
    )
    get play_request_path(request)
    assert_response :success
    page = Nokogiri::HTML(response.body)
    assert_equal SOURCE, page.at_css("blockquote.text-post-media")["data-text-post-permalink"]
    assert_equal 1, page.css("script[src='https://www.threads.com/embed.js']").size
    assert_equal "reload", page.at_css("meta[name='turbo-visit-control']")["content"]
    assert page.at_css("a[href='#{root_path}']"), "expected a link back to the home page"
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

  test "publishing with a new city notifies admin and admin can approve it into the directory" do
    sign_in_as(@publisher)
    notified = []

    stub_singleton(Telegram::AdminNotifier, :notify_new_city, ->(req, base_url:) { notified << [ req.city, base_url ] }) do
      post play_requests_path, params: {
        play_request: attributes(kind: "partner").merge(city: "NewCityville", source_url: "#{SOURCE}newcity")
      }
    end

    req = PlayRequest.find_by!(city: "NewCityville")
    assert_redirected_to play_request_path(req)
    assert req.open?
    assert_equal [ [ "NewCityville", "http://www.example.com" ] ], notified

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
    assert PlayRequest.known_city?("NewCityville")

    get play_request_path(req)
    assert_select "[data-testid='approve-city-box']", count: 0

    get root_path
    assert_select "select[name='country'] option", text: "Russia"
    assert_select "select[name='city'] option", text: "NewCityville"
  ensure
    City.where(name: "NewCityville").delete_all
    admin&.destroy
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
  ensure
    city&.destroy
  end

  private

  def sign_in_as(user)
    post session_path, params: { email: user.email }
  end

  def attributes(kind:)
    { kind: kind, city: "Moscow", sport: "Tennis", description: "Available on weekends", source_url: "#{SOURCE}?x=1" }
  end
end
