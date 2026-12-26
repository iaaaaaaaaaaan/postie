require "test_helper"

class Change::PlaceTest < ActiveSupport::TestCase
  test "a place is the domain that somebody registered, or an IP address" do
    {
      "https://example.com" => "example.com",
      "https://api.example.com:8443/v2/orders" => "example.com",
      "https://hooks.example.co.kr/in" => "example.co.kr",
      "https://hooks.us-east-1.amazonaws.com/123456789012/orders" => "amazonaws.com",
      "http://10.0.0.12:9000/events" => "10.0.0.12",
      "http://[::1]:9000/events" => "::1",
      "team@mail.example.com" => "example.com"
    }.each { |address, place| assert_equal place, Change::Place.of(address), address }
  end

  # Each of these is how some service hands out a key, with a key that looks like a name.
  test "two addresses that differ only where a service can put a key are one place" do
    {
      "https://%s.m.example.net" => "example.net",
      "https://%s.lambda-url.us-east-1.on.aws/" => "on.aws",
      "https://%s.execute-api.us-east-1.amazonaws.com/prod" => "amazonaws.com",
      "https://%s:%s@api.example.com/in" => "example.com",
      "https://api.example.com/hooks/catch/1234567/%s/" => "example.com",
      "https://api.example.com/in;key=%s" => "example.com",
      "https://api.example.com/in?code=%s" => "example.com",
      "https://api.example.com/in?%s=1" => "example.com",
      "https://api.example.com/in#%s" => "example.com",
      "%s@example.com" => "example.com",
      "add.task.%s@example.com" => "example.com",
      "billing@%s.example.com" => "example.com"
    }.each do |address, place|
      %w[ nhaattb kqwhbvxlrmzp 123456789012 7f3a9c1e5b8d2046 ABCD-EFGH-IJKL-MNOP correct-horse-battery-staple ].each do |key|
        assert_equal place, Change::Place.of(address.gsub("%s", key)), address
        assert_equal "at #{place}", Change::Side.address(address.gsub("%s", key)).text
      end
    end
  end

  test "what nobody registered, and what is no address, is no place" do
    [ "http://storage:9000/events", "https://orders.internal/in", "https://7f3a9c1e5b8d2046/", "https://123456789012/", "https://co.uk/",
      "7f3a9c1e5b8d2046", "https://api example.com/in", "a@b@c", "a@", "@", "https://", "https://?a=b", "ftp:x", "://", "" ].each do |text|
      assert_nil Change::Place.of(text), text
      assert_equal Change::Side::TYPED, Change::Side.address(text)
    end
  end
end
