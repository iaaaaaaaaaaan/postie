module PressTestHelper
  # Presses a button that is a form of its own: sends that form as the page has it. A test that sends the request by itself
  # passes also while the button is dead or leads elsewhere.
  def press(label)
    button = assert_select("form button[type=submit]:not([disabled])", text: label, count: 1).first
    form = button.ancestors("form").first

    public_send form["method"], form["action"], params: form.css("input[name]").to_h { |field| [ field["name"], field["value"] ] }
  end
end
