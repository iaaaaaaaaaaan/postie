require "test_helper"

class WireHelperTest < ActionView::TestCase
  {
    "404 page not found\n" => "404 page not found",
    "400: bad thing" => "400 bad thing",
    "400, bad thing" => "400 bad thing",
    "400 - bad thing" => "400 bad thing",
    "400:bad" => "400 bad",
    "400,missing channel" => "400 missing channel",
    "404-not-found" => "404 not-found",
    "410" => "410",
    "410:" => "410",
    "4100 is no channel" => "410 4100 is no channel",
    "400 -1 is not a quantity" => "400 -1 is not a quantity",
    "404 :id not found" => "404 :id not found"
  }.each do |response_body, words|
    test "the answer #{response_body.inspect} has its code once" do
      attempt = Attempt.new(response_code: response_body.first(3), response_body:)

      assert_equal words, answer_in_words(attempt)
    end
  end
end
