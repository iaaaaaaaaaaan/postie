require "test_helper"

class ScriptsTest < ActiveSupport::TestCase
  # assert_design changes the theme and the pointer of an open page. It would miss what a script decided when the page opened.
  test "no script asks for the theme or the pointer" do
    asking = Rails.root.glob("app/javascript/**/*.js").select { |script| script.read.match?(/prefers-color-scheme|\((any-)?(pointer|hover):|maxTouchPoints|ontouchstart/) }

    assert_empty asking, "leave it to a stylesheet"
  end
end
