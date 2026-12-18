require "test_helper"

# Every signature here was made outside of Ruby, with openssl dgst -sha256 -hmac, or comes from the documentation of the sender.
class Source::SignatureTest < ActiveSupport::TestCase
  {
    "github" => [ "It's a Secret to Everybody", "Hello, World!", "sha256=757107ea0eb2509fc211221cce984b8a37570b6d7586c22c46f4379c8b043e17" ],
    "shopify" => [ "client secret", '{"id":1}', "fydkXHoV9EU4hhNIe4CYtD+kPraPYbIi63h3zlNK/f4=" ],
    "generic" => [ "shared", '{"id":1}', "784eebf6d0d6249d1462ba70ca040a5080d99f1e428661406e7fe7ad1e217264" ],
    "stripe" => [ "whsec_test", '{"id":"evt_1"}', "t=1798700000,v1=e48ede89dc4be4e5ba11e19e7330124b0caf6893a92b6910fd7db45481404395" ]
  }.each do |key, (secret, body, value)|
    test "#{key} signs the body with the secret" do
      signature = Source::Kind.find(key).signature

      assert_nil signature.fault(value, body, secret:)
      assert_equal value, signature.write(body, secret:, at: Time.at(1798700000))

      [ [ value, "#{body} ", secret ], [ value, body, "#{secret}x" ], [ value.chop, body, secret ], [ "x", body, secret ] ].each do |given, sent, kept|
        assert_equal "The signature did not match.", signature.fault(given, sent, secret: kept)
      end
    end
  end

  test "a signature covers the bytes of a body that is not ASCII" do
    Source::Kind.signing.each do |kind|
      value = kind.signature.write("\"é\"", secret: "é")

      assert_nil kind.signature.fault(value, "\"é\"", secret: "é"), kind.key
      assert kind.signature.fault(value, "\"e\"", secret: "é"), kind.key
    end
  end

  class TimedTest < ActiveSupport::TestCase
    NOW = Time.at(1798700000)

    setup { @signature = Source::Kind.find("stripe").signature }

    test "one matching v1 is enough, among other entries in any order" do
      good = digest("secret")
      bad = digest("another secret")

      [ "t=#{NOW.to_i},v1=#{bad},v1=#{good}", "v1=#{good},t=#{NOW.to_i}", "t=#{NOW.to_i}, v1=#{good}, v0=#{bad}, payload=thin" ].each do |value|
        assert_nil fault(value), value
      end
    end

    test "only a v1 counts" do
      [ "t=#{NOW.to_i},v0=#{digest("secret")}", "t=#{NOW.to_i},#{digest("secret")}", "t=#{NOW.to_i},v1", "v1=#{digest("secret")}", ",", "=" ].each do |value|
        assert_equal "The signature did not match.", fault(value), value
      end
    end

    test "a signature lasts for 5 minutes, unless its age does not count" do
      value = @signature.write("{}", secret: "secret", at: NOW)

      assert_nil fault(value, at: NOW + 5.minutes)
      assert_equal "The signature is more than 5 minutes old.", fault(value, at: NOW + 5.minutes + 1.second)
      assert_nil fault(value, at: nil)
    end

    test "a changed time does not match" do
      value = @signature.write("{}", secret: "secret", at: NOW).sub("t=#{NOW.to_i}", "t=#{NOW.to_i + 600}")

      assert_equal "The signature did not match.", fault(value, at: NOW + 600)
    end

    private
      def digest(secret)
        OpenSSL::HMAC.hexdigest("SHA256", secret, "#{NOW.to_i}.{}")
      end

      def fault(value, at: NOW)
        @signature.fault(value, "{}", secret: "secret", at:)
      end
  end
end
