require "test_helper"
require "test_helpers/flow_parts_test_helper"

class MessageTextTest < ActiveSupport::TestCase
  include FlowPartsTestHelper

  test "the text from the page is what a person wrote, without the space that a pill brings at the end of a line" do
    user = field("body.user")
    first_line = [ words("Hi "), user, words(" "), words("\n") ]
    page = [ *first_line, user, words(" "), user, words(" and "), words("more "), user, words(" ") ]

    written = MessageText.read(page.to_json).parts

    assert_equal [ words("Hi "), user, words("\n"), user, words(" "), user, words(" and more "), user ], written
  end

  [
    "@here",
    "Done @here",
    "Done\n@here!",
    "(@here)",
    "*@here*"
  ].each do |text|
    test "#{text.inspect} has a call that a person typed" do
      assert_equal [ "@here" ], typed_calls(words(text))
    end
  end

  [
    "mina@here.example.com",
    "@here.example.com",
    "@hereby",
    "@here-1",
    "`@here`"
  ].each do |text|
    test "#{text.inspect} has none" do
      assert_empty typed_calls(words(text))
    end
  end

  test "a call is found around fields and in the text for each item" do
    assert_equal %w[ @here @channel ], typed_calls(words("@channel and "), field("body.user"), words(" @here"))
    assert_equal [ "@here" ], typed_calls(each_of("body.items", words("@here")))
  end

  test "right behind a field, a call can be the end of an address, and a pill for a call is none that a person typed" do
    assert_empty typed_calls(field("body.user"), words("@here"))
    assert_empty typed_calls(words("Look "), mention("here"), words(" now"))
  end

  test "a field from one item of a list is that field of each" do
    page = [ field("body.commits.0.message"), field("body.commits.12"), field("body.ref") ]

    assert_equal [ "message", "", "body.ref" ], MessageText.new(page).about_items_of("body.commits").pills.map(&:path)
  end

  private
    def typed_calls(*parts)
      MessageText.new(parts).typed_calls(%w[ @here @channel ])
    end
end
