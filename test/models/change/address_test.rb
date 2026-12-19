require "test_helper"

class Change::AddressTest < ActiveSupport::TestCase
  test "an address with nothing but names in it stays whole" do
    [
      "https://api.example.com/webhooks",
      "https://api.example.com",
      "https://api.example.com/",
      "https://api.example.com:8443/v2/order-events/OrderCreated",
      "http://10.0.0.12:9000/hooks/billing_2026",
      "https://sqs.us-east-1.amazonaws.com/123456789012/orders.fifo",
      "https://acme-events.s3.us-east-1.amazonaws.com",
      "https://matrix.example.org",
      "team@example.com",
      "on-call@example.com"
    ].each { assert_equal it, Change::Address.without_keys(it) }
  end

  test "whatever can be a key is out of it" do
    {
      "https://ops:hunter2@api.example.com/in" => "https://••••@api.example.com/in",
      "https://key-9f8e7d@api.example.com/in" => "https://••••@api.example.com/in",
      "https://q7w2hbvx9f8e7d.in.example.com:8443/orders" => "https://••••.in.example.com:8443/orders",
      "https://api.example.com/in?key=abc&token=plain" => "https://api.example.com/in?key=••••&token=••••",
      "https://api.example.com/in?plain" => "https://api.example.com/in?••••",
      "https://api.example.com/in#plain" => "https://api.example.com/in",
      "https://api.example.com/in/9f8e7d6c5b4a" => "https://api.example.com/in/••••",
      "https://api.example.com/hooks/T024BE7LD/B01/9XoYzQ" => "https://api.example.com/hooks/••••/••••/••••",
      "https://api.example.com/in/550e8400-e29b-41d4-a716-446655440000/orders" => "https://api.example.com/in/••••/orders",
      "https://api.example.com/in/live_abc.9f8e7d6c5b4a" => "https://api.example.com/in/••••",
      "https://api.example.com/in/kqwhbvxlrmzptdfs" => "https://api.example.com/in/••••",
      "https://api.example.com/in/aBcDeFgH" => "https://api.example.com/in/••••",
      "https://api.example.com/a%2Fb" => "https://api.example.com/••••",
      "https://api.example.com/correcthorsebatterystaple" => "https://api.example.com/••••",
      "http://[::1]:9000/in" => "http://[::1]:9000/in",
      "deploys-aaaakq7w2hbvxlrm@example.com" => "••••@example.com",
      "q7w2hbvx.x9y8z7@in.example.com" => "••••@in.example.com",
      "orders@q7w2hbvx9f8e7d.example.com" => "orders@••••.example.com",
      "aaaakq7w2hbvxlrm" => "••••"
    }.each { |address, shown| assert_equal shown, Change::Address.without_keys(address) }
  end

  test "what is no address loses its keys as well" do
    [ "", "://", "https://", "https://?a=b", "https:///x", "a@b@c", "https://a@b@c/d", "ftp://x" ].each do |text|
      assert_kind_of String, Change::Address.without_keys(text)
    end
    assert_equal "https://••••@c/d", Change::Address.without_keys("https://a@b@c/d")
  end
end
