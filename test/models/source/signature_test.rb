require "test_helper"

# Every signature here was made outside of Ruby, with openssl dgst -hmac, or comes from the documentation of the sender.
class Source::SignatureTest < ActiveSupport::TestCase
  URL = "https://postie.example.com/hooks/a"

  {
    "github" => [ "It's a Secret to Everybody", "Hello, World!", "sha256=757107ea0eb2509fc211221cce984b8a37570b6d7586c22c46f4379c8b043e17" ],
    "shopify" => [ "client secret", '{"id":1}', "fydkXHoV9EU4hhNIe4CYtD+kPraPYbIi63h3zlNK/f4=" ],
    "trello" => [ "app secret", '{"id":1}', "2hjfqHPg36iCDbah8xOZ7IyeTDc=" ],
    "dropbox" => [ "app secret", '{"id":1}', "62a0f5a6cc33a729d6c897916f510ddd68007689850d6b98f56c60fd7eda73a0" ],
    "meta" => [ "app secret", '{"id":1}', "sha256=62a0f5a6cc33a729d6c897916f510ddd68007689850d6b98f56c60fd7eda73a0" ],
    "asana" => [ "app secret", '{"id":1}', "62a0f5a6cc33a729d6c897916f510ddd68007689850d6b98f56c60fd7eda73a0" ],
    "generic" => [ "shared", '{"id":1}', "784eebf6d0d6249d1462ba70ca040a5080d99f1e428661406e7fe7ad1e217264" ],
    "stripe" => [ "whsec_test", '{"id":"evt_1"}', "t=1798700000,v1=e48ede89dc4be4e5ba11e19e7330124b0caf6893a92b6910fd7db45481404395" ]
  }.each do |key, (secret, body, value)|
    test "#{key} signs the body with the secret" do
      signature = Source::Kind.find(key).signature

      assert_nil signature.fault(value, body, secret:, urls: [ "https://another.example.com/hooks/a", URL ])
      assert_equal value, signature.write(body, secret:, url: URL, at: Time.at(1798700000))

      [ [ value, "#{body} ", secret ], [ value, body, "#{secret}x" ], [ value.chop, body, secret ], [ "x", body, secret ] ].each do |given, sent, kept|
        assert_equal "The signature did not match.", signature.fault(given, sent, secret: kept, urls: [ URL ])
      end
    end
  end

  test "the signature of Trello covers the URL too" do
    signature = Source::Kind.find("trello").signature

    assert_equal "The signature did not match.", signature.fault("2hjfqHPg36iCDbah8xOZ7IyeTDc=", '{"id":1}', secret: "app secret", urls: [ "#{URL}b" ])
  end

  test "a signature covers the bytes of a body that is not ASCII" do
    Source::Kind.signing.each do |kind|
      value = kind.signature.write("a=é", secret: "é")

      assert_nil kind.signature.fault(value, "a=é", secret: "é"), kind.key
      assert kind.signature.fault(value, "a=e", secret: "é"), kind.key
    end
  end

  # The URLs and the fields come from the tests of Twilio's own libraries.
  class FormTest < ActiveSupport::TestCase
    URL = "https://mycompany.com/myapp.php?foo=1&bar=2"
    FIELDS = "To=%2B18005551212&From=%2B14158675309&Digits=1234&Caller=%2B14158675309&CallSid=CA1234567890ABCDE"

    setup { @signature = Source::Kind.find("twilio").signature }

    test "it covers the URL and the fields, by name" do
      assert_equal "RSOYDt4T1cUTdK1PDd93/VVr8B8=", @signature.write(FIELDS, url: URL, secret: "12345")
      assert_nil fault("RSOYDt4T1cUTdK1PDd93/VVr8B8=")
      [ { body: "#{FIELDS}&a=1" }, { body: FIELDS.sub("Digits=1234", "Digits=1235") }, { url: URL.sub("bar=2", "bar=3") }, { secret: "1234" } ].each do |changed|
        assert_equal "The signature did not match.", fault("RSOYDt4T1cUTdK1PDd93/VVr8B8=", **changed), changed
      end
    end

    test "the sender can have signed the URL with its port, or without it" do
      with_port = URL.sub(".com", ".com:443")

      [ URL, with_port ].each do |url|
        assert_nil fault("RSOYDt4T1cUTdK1PDd93/VVr8B8=", url:)
        assert_nil fault("kvajT1Ptam85bY51eRf/AJRuM3w=", url:)
      end
    end

    test "a name that came more than once counts each value once, in order" do
      assert_equal @signature.write("a=1&a=2", url: URL, secret: "12345"), @signature.write("a=2&a=1&a=2", url: URL, secret: "12345")
    end

    test "for a body of another type it covers the URL, which has the digest of the body" do
      url = "#{URL}&bodySHA256=0a1ff7634d9ab3b95db5c9a2dfe9416e41502b283a80c7cf19632632f96e6620"
      body = '{"property": "value", "boolean": true}'

      assert_nil fault("a9nBmqA0ju/hNViExpshrM61xv4=", url:, body:)
      [ "{}", "", "a=1" ].each { |other| assert_equal "The signature did not match.", fault("a9nBmqA0ju/hNViExpshrM61xv4=", url:, body: other), other }
    end

    test "a name without a value counts" do
      signed_url = @signature.write("", url: URL, secret: "12345")

      assert_nil fault(signed_url, body: "")
      [ "a", "a=", "{}" ].each { |other| assert_equal "The signature did not match.", fault(signed_url, body: other), other }
    end

    test "a form that postie cannot read does not match" do
      assert_equal "The signature did not match.", fault("RSOYDt4T1cUTdK1PDd93/VVr8B8=", body: "a=%zz")
    end

    private
      def fault(value, body: FIELDS, url: URL, secret: "12345")
        @signature.fault(value, body, secret:, urls: [ url ])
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
