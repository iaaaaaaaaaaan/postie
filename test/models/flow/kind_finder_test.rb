require "test_helper"

# Few keyboards have the "·" in the kind of an event.
class Flow::KindFinderTest < ActiveSupport::TestCase
  setup do
    @source = sources(:github)
    @source.events.create!(headers: {}, body: "{}", topic: "pull_request · opened")
  end

  test "words find the kind that came with them" do
    typed = [ "pull request opened", "Pull_Request.opened", "pull_request · opened" ]

    assert_equal [ "pull_request · opened" ] * 3, found(*typed)
  end

  test "a kind of GitHub that has not come yet has its action after the first word" do
    assert_equal [ "issues · closed", "ping" ], found("issues closed", "ping")
  end

  test "what comes from any other sender stays as a person typed it" do
    @source = sources(:shop)

    assert_equal [ "order paid" ], found("order paid")
  end

  test "words stay as they are when the source of a draft is gone" do
    @source = nil

    assert_equal [ "issues closed" ], found("issues closed")
  end

  private
    def found(*words)
      words.map { |one| Flow::KindFinder.new(@source).find(one) }
    end
end
