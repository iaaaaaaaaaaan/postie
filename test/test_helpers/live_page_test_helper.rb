module LivePageTestHelper
  # An open page waits five times as long as it takes to load before it reads itself again, and a save of code runs it first, in
  # a process of its own. So on a busy computer, both show what is new later than Capybara waits for what a person does.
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
