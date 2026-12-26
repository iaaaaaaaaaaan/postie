module LivePageTestHelper
  # An open page that is slow to load twice in a row waits five times as long before it reads itself again. So on a busy
  # computer, it can take this long to show what is new.
  CATCH_UP = 10

  # The page does so when its stream connects.
  def read_again
    page.execute_script <<~JS
      const stream = document.querySelector("turbo-cable-stream-source")
      document.title = "Not yet"
      document.addEventListener("turbo:load", () => document.title = "Read again", { once: true })
      stream.removeAttribute("connected")
      stream.setAttribute("connected", "")
    JS
    assert_title "Read again", wait: CATCH_UP
  end
end
