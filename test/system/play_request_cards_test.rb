require "application_system_test_case"

class PlayRequestCardsTest < ApplicationSystemTestCase
  driven_by :selenium, using: :headless_chrome, screen_size: [ 1280, 900 ]

  test "Threads card opens from the description and keeps its own controls" do
    publisher = User.create!(email: "threads-card@example.com")
    request = PlayRequest.create!(
      user: publisher, kind: "partner", city: "Bali", sport: "Tennis",
      description: "Looking for someone to play tennis with this weekend. " * 8,
      source_url: "https://www.threads.com/@player/post/card", published_at: Time.current
    )

    visit root_path
    within "#play-requests article" do
      find("button[aria-expanded=false]").click
      assert_selector "button[aria-expanded=true]"
      assert_current_path root_path

      find("button[aria-expanded=true]").click
      assert_selector "button[aria-expanded=false]"
      assert_current_path root_path

      source = find_link("Post on Threads")
      page.execute_script(<<~JS, source)
        arguments[0].addEventListener("click", event => {
          event.preventDefault();
          window.clickedThreadsUrl = event.currentTarget.href;
        }, {once: true});
      JS
      source.click
      assert_equal request.source_url, page.evaluate_script("window.clickedThreadsUrl")
      click_link "Respond"
    end
    assert_current_path(play_request_path(request)) { |url| url.fragment == "respond" }

    visit root_path
    assert_selector "#play-requests button[aria-expanded=false]"
    description = find("#play-requests [data-play-request-description-target=description]")
    page.execute_script('arguments[0].scrollIntoView({block: "center"})', description)
    page.driver.browser.action.move_to(description.native).click.perform
    assert_current_path play_request_path(request)
  end
end
