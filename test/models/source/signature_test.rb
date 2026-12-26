require "test_helper"

# Every signature here was made outside of Ruby, with openssl dgst -hmac, or comes from the documentation of the sender.
class Source::SignatureTest < ActiveSupport::TestCase
  {
    "github" => [ "It's a Secret to Everybody", "Hello, World!", "sha256=757107ea0eb2509fc211221cce984b8a37570b6d7586c22c46f4379c8b043e17" ],
    "generic" => [ "shared", '{"id":1}', "784eebf6d0d6249d1462ba70ca040a5080d99f1e428661406e7fe7ad1e217264" ]
  }.each do |key, (secret, body, value)|
    test "#{key} signs the body with the secret" do
      signature = Source::Kind.find(key).signature

      assert signature.proves?(value, body, secret:)
      assert_equal value, signature.write(body, secret:)
      [ [ value, "#{body} ", secret ], [ value, body, "#{secret}x" ], [ value.chop, body, secret ], [ "x", body, secret ] ].each do |given, sent, kept|
        assert_not signature.proves?(given, sent, secret: kept)
      end
    end
  end

  test "a signature covers the bytes of a body that is not ASCII" do
    signature = Source::Kind::GENERIC.signature
    value = signature.write("a=é", secret: "é")

    assert signature.proves?(value, "a=é", secret: "é")
    assert_not signature.proves?(value, "a=e", secret: "é")
  end
end
