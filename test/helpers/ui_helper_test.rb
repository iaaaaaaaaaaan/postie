require "test_helper"

class UiHelperTest < ActionView::TestCase
  test "a button is a button, a link, or a form by its destination" do
    assert_select fragment(view.ui_button("Save")), "button[type=button]", text: "Save"
    assert_select fragment(view.ui_button("Open", href: "/events")), "a[href='/events']", text: "Open"

    form = fragment(view.ui_button("Delete", href: "/events/1", method: :delete))
    assert_select form, "form[action='/events/1'] button", text: "Delete"
    assert_select form, "input[name=_method][value=delete]"
  end

  test "an icon button has its label as its name and as a tooltip" do
    button = fragment(view.ui_icon_button(:close, "Close"))

    assert_select button, "button[aria-label=Close]", text: ""
    assert_select button, ".tooltip-text", text: "Close"
  end

  test "a button has no icon off its list, and none that a badge has" do
    assert_raises(ArgumentError) { view.ui_button("Check now", icon: :refresh) }
    assert_raises(ArgumentError) { view.ui_icon_button(:refresh, "Check now") }

    of_badges = [ UiHelper::TONES, UiHelper::STATUSES, ConnectionsHelper::HOLDS, WireHelper::HEALTHS ].flat_map { |looks| looks.values.pluck(:icon) }
    assert_empty of_badges & (UiHelper::BUTTON_ICONS | UiHelper::ICON_BUTTON_ICONS)
  end

  test "an unknown name raises" do
    assert_raises(KeyError) { view.ui_icon(:missing) }
    assert_raises(KeyError) { view.ui_button("Save", variant: :missing) }
    assert_raises(KeyError) { view.ui_button("Save", size: :missing) }
    assert_raises(KeyError) { view.ui_icon_button(:close, "Close", variant: :primary) }
    assert_raises(KeyError) { view.ui_badge("New", tone: :missing) }
    assert_raises(KeyError) { view.ui_status(:missing) }
  end

  test "an icon is hidden from assistive technology unless it has a label" do
    assert_select fragment(view.ui_icon(:search)), "svg[aria-hidden=true]"
    assert_select fragment(view.ui_icon(:search, label: "Search")), "svg[role=img][aria-label=Search]"
  end

  { queued: "Queued", paused: "Paused", retrying: "Retrying", delivered: "Delivered", skipped: "Skipped", failed: "Failed" }.each do |status, label|
    test "a #{status} delivery shows an icon and a label" do
      badge = fragment(view.ui_status(status.to_s))

      assert_select badge, ".badge", text: label
      assert_select badge, ".badge svg"
    end
  end

  test "each delivery status has its own icon" do
    icons = UiHelper::STATUSES.keys.map { |status| fragment(view.ui_status(status)).at_css("path")["d"] }

    assert_equal icons.uniq, icons
  end

  %i[ neutral info success warning danger ].each do |tone|
    test "a #{tone} alert shows an icon and a title" do
      alert = fragment(view.render("ui/alert", title: "Delivery failed", tone:))

      assert_select alert, ".alert svg"
      assert_select alert, ".alert", text: "Delivery failed"
    end
  end

  test "a dialog can be inside a form" do
    dialog = fragment(view.render("ui/dialog", id: "new", title: "New source", trigger: "", footer: "") { "Body" })

    assert_select dialog, "form", count: 0
  end

  test "a search keeps the filters in its address" do
    toolbar = fragment(view.render("ui/toolbar", search_href: "/events?status=failed&source[]=1&source[]=2&q=old", search_label: "Search"))

    assert_equal [ [ "status", "failed" ], [ "source[]", "1" ], [ "source[]", "2" ] ],
      toolbar.css("input[type=hidden]").map { |input| [ input["name"], input["value"] ] }
  end

  test "the navigation marks the item that the screen names" do
    shell = fragment(view.render("ui/shell", nav: [
      { label: "The wire", short: "Wire", href: "/", icon: :wire },
      { label: "Sources", href: "/sources", icon: :sources, current: true }
    ]) { "Body" })

    assert_equal [ "Sources" ], shell.css("[aria-current=page] .shell-place-label").map(&:text)
  end

  test "a place of the navigation says what is happening there, and the places at the foot come last" do
    shell = fragment(view.render("ui/shell", nav: [
      { label: "Your account", short: "Account", href: "/account", icon: :person, foot: true },
      { label: "Connections", short: "Connect", href: "/connections", icon: :connections, live: "1 of 2 failing", tone: :danger }
    ], foot: "Sign out") { "Body" })

    assert_equal [ [ "Connections", "Connect", "1 of 2 failing" ], [ "Your account", "Account" ] ],
      shell.css(".shell-place").map { |place| place.css("> span:not(.shell-place-icon)").map(&:text) }
    assert_select shell, ".shell-place:has(.shell-place-dot)", text: /Connections/, count: 1
    assert_select shell, ".shell-foot", text: /Your account.*Sign out/m
  end

  test "the bars of an hour have the height of their count, and a title in words" do
    bars = Array.new(12) { Wire::Strip::Bar.new(delivered: 0, troubled: 0, unsent: 0) }
    bars[10] = Wire::Strip::Bar.new(delivered: 2, troubled: 1, unsent: 1)
    bars[11] = Wire::Strip::Bar.new(delivered: 8, troubled: 0, unsent: 0)
    chart = fragment(view.render("ui/hour_bars", bars:, ceiling: 8)).at_css("svg")

    assert_equal "Events every 5 minutes, the last hour. Most 8, the last 5 min. 1 failed or retrying.", chart["aria-label"]
    assert_equal [ "60 to 55 min ago: 0 events", "10 to 5 min ago: 4 events, 1 failed or retrying, 1 not sent", "The last 5 min: 8 events" ],
      chart.css("title").map(&:text).values_at(0, 10, 11)
    assert_equal [ [ "hour-bar-delivered", "19.0", "5.0" ], [ "hour-bar-troubled", "16.5", "2.5" ], [ "hour-bar-unsent", "14.5", "1.5" ], [ "hour-bar-delivered", "4.0", "20.0" ] ],
      chart.css("rect:not(.hour-bar-hit)").map { it.to_h.values_at("class", "y", "height") }
  end

  test "the chart ceiling is the next round number" do
    assert_equal [ 2, 4, 10, 100, 100, 200 ], [ 0, 3, 5, 96, 100, 101 ].map { |maximum| view.ui_chart_ceiling(maximum) }
  end

  private
    def fragment(html)
      Nokogiri::HTML5.fragment(html)
    end
end
