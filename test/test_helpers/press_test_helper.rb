module PressTestHelper
  # Sends what a browser sends when a person presses this button of the page: its form, as the page has it. A test that
  # sends the request by itself passes also while the button is dead or leads elsewhere.
  def press(label)
    button = assert_select("form button[type=submit]:not([disabled])", text: label, count: 1).first
    form = button.ancestors("form").first

    process form["method"], form["action"], params: form.css("input[name]").to_h { |field| [ field["name"], field["value"] ] }
  end
end
