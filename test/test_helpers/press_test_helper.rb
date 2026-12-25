module PressTestHelper
  # Presses a button that is a form of its own: sends that form as the page has it. A test that sends the request by itself
  # passes also while the button is dead or leads elsewhere.
  def press(label)
    # On a phone, a row of a menu can stand for the button. It is the same press.
    form = assert_select("form button[type=submit]:not([disabled])", text: label).map { it.ancestors("form").first }.uniq(&:to_h).sole

    public_send form["method"], form["action"], params: form.css("input[name]").to_h { |field| [ field["name"], field["value"] ] }
  end
end
