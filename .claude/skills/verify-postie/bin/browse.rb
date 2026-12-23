#!/usr/bin/env ruby
# Headless-Chrome driver for postie. Invoked via `verify browse RUN_ID STEP...`.
# Steps run in order; the first failure exits 1 after saving a failure screenshot.
#
#   visit:/path              navigate (relative to the run's URL)
#   back | reload            press Back or reload in the browser
#   click:Text               click a link or button by its visible text / aria-label
#   mail:N                   open /letter_opener, and reload it for up to 15s until it lists N mails
#   letter:Text              click a link in the newest mail, after mail:N
#   toggle:Text              open or close a menu by the text of its <summary>
#   fill:Label=value         fill a field by its label, placeholder, name or id
#   paste:Text               paste Text where the keyboard is, with the paste event of Ctrl+V or Cmd+V; \n is a line break
#   check:Label | uncheck:Label | choose:Label | select:Option@Label
#   see:Text                 assert text is visible (waits up to 5s)
#   nosee:Text               assert text is absent
#   title:Text               assert the page <title> equals Text
#   path:/expected           assert the current path
#   shot:name                save name.png + name.html into the evidence dir
#   wait:Text                like see:, but waits up to 15s
#   size:390x844             set the viewport, which can be narrower than a Chrome window
#   scheme:dark              set the preferred color scheme, light or dark
#   zone:Asia/Seoul          set the time zone that the browser says, as after a trip
#   run:command              run a shell command from the repo root, and fail if it fails
require "capybara"
require "selenium-webdriver"
require "fileutils"

base = ENV.fetch("BASE_URL")
evidence = ENV.fetch("EVIDENCE_DIR")
FileUtils.mkdir_p(evidence)

Capybara.register_driver(:postie_chrome) do |app|
  opts = Selenium::WebDriver::Chrome::Options.new
  %w[--headless=new --window-size=1280,900 --disable-gpu].each { |a| opts.add_argument(a) }
  # While Chrome checks passwords for leaks, a page can stop receiving keystrokes after a sign-in.
  opts.add_preference("profile.password_manager_leak_detection", false)
  Capybara::Selenium::Driver.new(app, browser: :chrome, options: opts)
end
Capybara.default_driver = :postie_chrome
Capybara.run_server = false
Capybara.app_host = base
Capybara.default_max_wait_time = 5
Capybara.enable_aria_label = true
PAGE = Capybara::Session.new(:postie_chrome)
def page = PAGE

def shot(dir, name)
  page.save_screenshot(File.join(dir, "#{name}.png"))
  File.write(File.join(dir, "#{name}.html"), page.html)
  puts "  saved #{File.join(dir, name)}.{png,html}"
end

abort "usage: browse.rb STEP..." if ARGV.empty?
step = nil
begin
  ARGV.each do |s|
    step = s
    kind, arg = s.split(":", 2)
    puts "> #{s}"
    case kind
    when "visit"  then page.visit(arg)
    when "back"   then page.go_back
    when "reload" then page.refresh
    when "click"  then page.click_on(arg)
    when "mail"
      15.times { page.visit("/letter_opener"); break if page.has_css?(".letter-opener li", count: Integer(arg), wait: 1) }
      page.assert_selector(".letter-opener li", count: Integer(arg), wait: 0)
    when "letter" then page.within_frame(page.find("iframe")) { page.within_frame(page.find("iframe")) { page.click_on(arg) } }
    when "toggle" then page.find("summary", text: arg).click
    when "fill"   then label, value = arg.split("=", 2); page.fill_in(label, with: value)
    when "paste"
      page.execute_script(<<~JS, arg.gsub("\\n", "\n"))
        const data = new DataTransfer()
        data.setData("text/plain", arguments[0])
        document.activeElement.dispatchEvent(new ClipboardEvent("paste", { clipboardData: data, bubbles: true, cancelable: true }))
      JS
    when "check"  then page.check(arg)
    when "uncheck" then page.uncheck(arg)
    when "choose" then page.choose(arg)
    when "select" then opt, label = arg.split("@", 2); page.select(opt, from: label)
    when "see"    then page.assert_text(arg)
    when "wait"   then page.assert_text(arg, wait: 15)
    when "nosee"  then page.assert_no_text(arg)
    when "title"  then page.assert_title(arg)
    when "path"   then page.assert_current_path(arg)
    when "shot"   then shot(evidence, arg)
    when "run"    then system(arg, exception: true)
    when "size"
      width, height = arg.split("x").map { |side| Integer(side) }
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width:, height:, deviceScaleFactor: 1, mobile: false)
    when "scheme"
      page.driver.browser.execute_cdp("Emulation.setEmulatedMedia", features: [ { name: "prefers-color-scheme", value: arg } ])
    when "zone"
      page.driver.browser.execute_cdp("Emulation.setTimezoneOverride", timezoneId: arg)
    else raise ArgumentError, "unknown step kind '#{kind}'"
    end
  end
  puts "OK title=#{page.title.inspect} url=#{page.current_url}"
rescue StandardError => e
  warn "FAIL at step #{step.inspect}: #{e.class}: #{e.message.lines.first}"
  begin; shot(evidence, "FAILED"); rescue StandardError; end
  exit 1
ensure
  page.driver.quit
end
