require "test_helper"

class Webhook::PasteTest < ActiveSupport::TestCase
  test "a JSON body is what a sender posts with it" do
    webhook = read(%(\uFEFF  {"action": "opened",\r\n"number": 7}\n))

    assert_equal [ "POST", %({"action": "opened",\n"number": 7}) ], [ webhook.request_method, webhook.body ]
    assert_equal({ "content-type" => "application/json", "content-length" => "33" }, webhook.headers)
  end

  test "a paste that is no JSON says why" do
    {
      "" => "Paste a JSON body first.",
      %({"action": "opened",}) => "That is not JSON: expected object key, got: '}' at line 1 column 21.",
      %([1, 2) => "That is not JSON: expected ',' or ']' after array value at line 1 column 6.",
      "Deploy is done" => "That is not JSON.",
      "[#{"1" * 1_001}]" => "The JSON has a number of more than 1,000 digits, which is more than postie reads."
    }.each do |text, reason|
      assert_equal Webhook::Unreadable.new(422, reason), read(text), text
    end

    assert_equal Webhook::Unreadable.new(413, "The paste is larger than 64 KB. A larger body has to come to the URL."), read(JSON.generate("a" * 64.kilobytes))
    assert_kind_of Webhook, read("[\r\n#{"1,\r\n" * 16_400}1\r\n]"), "a line break is one character"
  end

  private
    def read(text)
      Webhook::Paste.read(text)
    end
end
