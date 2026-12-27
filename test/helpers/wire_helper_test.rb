require "test_helper"

class WireHelperTest < ActionView::TestCase
  NEAR = %w[
    localhost
    localhost.
    nas
    postie.local
    postie.internal
    postie.home.arpa
    postie.lan
    postie.lan.
    postie.home
    postie.corp
    postie.test
    0.0.0.0
    127.0.0.1
    192.168.0.7
    100.101.102.103
    169.254.1.2
    [::]
    [::1]
    [fe80::1]
    [fd00::1]
  ]

  FAR = %w[
    postie.example.com
    postie.example.com.
    local.example.com
    lan.example.com
    100.1.2.3
    93.184.216.34
    [2001:4860:4860::8888]
  ]

  test "no service on the internet reaches a host that only this machine or this network knows" do
    assert_equal NEAR, (NEAR + FAR).select { |host| out_of_reach?(host) }
  end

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
