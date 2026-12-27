module LivePageTestHelper
  # A page that misses a signal, as while it loads, refreshes within 10 seconds.
  CATCH_UP = 15

  def refresh_page
    page.execute_script <<~JS
      document.title = "Not yet"
      document.addEventListener("turbo:load", () => document.title = "Refreshed", { once: true })
      Turbo.renderStreamMessage('<turbo-stream action="refresh" method="morph" scroll="preserve"></turbo-stream>')
    JS
    assert_title "Refreshed", wait: CATCH_UP
  end
end
