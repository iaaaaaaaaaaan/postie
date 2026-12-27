require "test_helper"

class AttemptsHelperTest < ActionView::TestCase
  test "JSON is laid out with each number as it was sent" do
    laid_out = <<~JSON.chomp
      {
        "price": 10.00,
        "id": 12345678901234567890.5,
        "most": 1e400
      }
    JSON

    assert_equal laid_out, pretty_json('{"price":10.00,"id":12345678901234567890.5,"most":1e400}')
  end

  test "JSON that has a key twice is shown as it came, or the first one would be missing" do
    twice = '{"price": 1, "price": 2}'

    assert_equal twice, pretty_json(twice)
  end
end
