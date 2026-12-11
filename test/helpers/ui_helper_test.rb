require "test_helper"

class UiHelperTest < ActionView::TestCase
  test "a button is a button, a link, or a form by its destination" do
    assert_select fragment(view.ui_button("Save")), "button[type=button]", text: "Save"
    assert_select fragment(view.ui_button("Open", href: "/events")), "a[href='/events']", text: "Open"

    form = fragment(view.ui_button("Delete", href: "/events/1", method: :delete))
    assert_select form, "form[action='/events/1'] button", text: "Delete"
    assert_select form, "input[name=_method][value=delete]"
  end

  test "an icon-only button keeps its label as its name and as a tooltip" do
    button = fragment(view.ui_button("Refresh", icon: :refresh, icon_only: true))

    assert_select button, "button[aria-label=Refresh]", text: ""
    assert_select button, ".tooltip-text", text: "Refresh"
  end

  test "an icon-only button without an icon raises" do
    assert_raises(ArgumentError) { view.ui_button("Refresh", icon_only: true) }
  end

  test "an unknown name raises" do
    assert_raises(KeyError) { view.ui_icon(:missing) }
    assert_raises(KeyError) { view.ui_button("Save", variant: :missing) }
    assert_raises(KeyError) { view.ui_button("Save", size: :missing) }
    assert_raises(KeyError) { view.ui_badge("New", tone: :missing) }
    assert_raises(KeyError) { view.ui_status(:missing) }
  end

  test "an icon is hidden from assistive technology unless it has a label" do
    assert_select fragment(view.ui_icon(:search)), "svg[aria-hidden=true]"
    assert_select fragment(view.ui_icon(:search, label: "Search")), "svg[role=img][aria-label=Search]"
  end

  { pending: "Pending", delivered: "Delivered", skipped: "Skipped", failed: "Failed" }.each do |status, label|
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
      { label: "Events", href: "/events", icon: :events },
      { label: "Sources", href: "/sources", icon: :sources, current: true }
    ]) { "Body" })

    assert_equal [ "Sources" ], shell.css("[aria-current=page]").map { |link| link.text.strip }
  end

  test "the menu of the shell holds the account" do
    shell = fragment(view.render("ui/shell", nav: [], account: "one@example.com") { "Body" })
    menu = shell.at_css("button[aria-controls]")["aria-controls"]

    assert_includes shell.at_css("##{menu}").text, "one@example.com"
  end

  test "the chart ceiling is the next round number" do
    assert_equal [ 2, 4, 10, 100, 100, 200 ], [ 0, 3, 5, 96, 100, 101 ].map { |maximum| view.ui_chart_ceiling(maximum) }
  end

  private
    def fragment(html)
      Nokogiri::HTML5.fragment(html)
    end
end
