require "application_system_test_case"

class MobileHomepageTest < ApplicationSystemTestCase
  driven_by :selenium, using: :headless_chrome, screen_size: [ 393, 800 ], options: { name: :mobile_chrome } do |options|
    options.add_emulation(device_metrics: { width: 393, height: 800, pixelRatio: 1, touch: true, mobile: true })
  end

  test "mobile chat fits above the keyboard and releases the page when closed" do
    visit root_path
    click_button "OK" if has_button?("OK", wait: 3)
    page.execute_script("window.scrollTo(0, 320)")
    scroll_position = page.evaluate_script("window.scrollY")
    assert_operator scroll_position, :>, 0

    launcher = find("[data-ai-chat-target='button']")
    launcher.click
    assert_selector "dialog:modal"
    assert_equal false, page.evaluate_script("document.activeElement.matches('textarea')")
    assert_equal "hidden", page.evaluate_script("getComputedStyle(document.documentElement).overflowY")

    page.execute_script(<<~JS)
      Object.defineProperties(visualViewport, {
        height: { configurable: true, value: 350 },
        offsetTop: { configurable: true, value: 18 }
      })
      visualViewport.dispatchEvent(new Event("resize"))
    JS
    panel_bottom = page.evaluate_script("document.querySelector('dialog:modal').getBoundingClientRect().bottom")
    assert_operator panel_bottom, :<=, 368

    find("dialog:modal button[data-action='ai-chat#close']").click
    assert_no_selector "dialog[open]"
    assert_equal scroll_position, page.evaluate_script("window.scrollY")
    refute_equal "hidden", page.evaluate_script("getComputedStyle(document.documentElement).overflowY")

    page.execute_script("delete visualViewport.height; delete visualViewport.offsetTop")
    launcher.click
    assert_selector "dialog:modal"
    page.execute_script('document.dispatchEvent(new Event("turbo:before-cache"))')
    assert_no_selector "dialog[open]"
    assert_selector "[data-ai-chat-target='button'][aria-expanded='false']"
  end

  test "primary mobile controls have larger touch targets and request pagination has a single label" do
    7.times do |index|
      PlayRequest.create!(
        user: users(:one), kind: "partner", sport: "Padel", city: "Canggu",
        description: "Looking for a partner", source_url: "https://www.threads.com/@player/post/mobile#{index}",
        published_at: Time.current
      )
    end

    visit root_path
    assert_no_selector "p", exact_text: "Looking from Threads"

    pagination = find("nav[aria-label='Pagination · Looking from Threads']")
    assert_selector "nav [aria-current='page']", text: "1"
    controls = [
      find("#filter-form button[name='sport']", match: :first),
      find("#play-requests article a", text: "Post on Threads", match: :first),
      pagination.find_link("2"),
      pagination.find_link("Next")
    ]
    controls.each do |control|
      width, height = page.evaluate_script("arguments[0].getBoundingClientRect().toJSON()", control).values_at("width", "height")
      assert_operator width, :>=, 48
      assert_operator height, :>=, 48
    end
  end
end
