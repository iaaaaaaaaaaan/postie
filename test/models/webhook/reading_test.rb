require "test_helper"

class Webhook::ReadingTest < ActiveSupport::TestCase
  FORM = "application/x-www-form-urlencoded"
  TEXT = "text/plain; charset=UTF-8"
  NOT_JSON = "The body is not JSON in UTF-8."
  TOO_DEEP = "The JSON has more than 90 levels inside each other, which is all that postie reads."
  LONG_NUMBER = "The JSON has a number of more than 1,000 digits, which is more than postie reads."
  HALF = "[\"\\ud801#{"7" * 1000}\"]" # half of a character, and the digits of a long number after it

  [
    [ '{"a":1}', nil, "json", { "a" => 1 } ],
    [ '{"a":1}', FORM, "json", { "a" => 1 } ],
    [ ' [ "%&=+;" ]', TEXT, "json", [ "%&=+;" ] ],
    [ '"a=b"', FORM, "json", "a=b" ],
    [ "2.50", "application/json", "json", 2.5 ],
    [ "{}", "application/xml", "json", {} ],
    [ "a=1&b=%C3%A9+x&c&a=2&a=", FORM, "form", { "a" => [ "1", "2", "" ], "b" => "é x", "c" => "" } ],
    [ "a=1", "#{FORM.upcase}; charset=utf-8", "form", { "a" => "1" } ],
    [ "text=caf\u00e9 at 5", FORM, "form", { "text" => "café at 5" } ],
    [ "a=%00", FORM, "form", { "a" => "\0" } ],
    [ "payload=%7B%22a%22%3A1%7D", FORM, "payload", { "a" => 1 } ],
    [ "payload=%7B%7D&b=1", FORM, "form", { "payload" => "{}", "b" => "1" } ],
    [ "payload=5", FORM, "form", { "payload" => "5" } ],
    [ "payload=%7Ba", FORM, "form", { "payload" => "{a" } ],
    [ "payload=1&payload=2", FORM, "form", { "payload" => [ "1", "2" ] } ],
    [ "Deploy 2.10\nis done", FORM, "text", "Deploy 2.10\nis done" ],
    [ "a=1", TEXT, "text", "a=1" ],
    [ "2.10", TEXT, "text", "2.10" ],
    [ "{a", TEXT, "text", "{a" ],
    [ "[#{"7" * 1000}]", "application/json", "json", [ ("7" * 1000).to_i ] ],
    [ "[0.#{"7" * 1000}e-5]", "application/json", "json", [ 7.fdiv(9) / 100_000 ] ],
    [ "[\"\\\" #{"7" * 1001}\"]", "application/json", "json", [ "\" #{"7" * 1001}" ] ],
    [ "[\"\\u#{"0" * 3}4#{"7" * 2_000}\"]", "application/json", "json", [ "\u0004#{"7" * 2_000}" ] ],
    [ "[#{"7" * 1001}]", TEXT, "text", "[#{"7" * 1001}]" ],
    [ "[" * 1_000_001, TEXT, "text", "[" * 1_000_001 ],
    [ HALF, TEXT, "text", HALF ],
    [ "payload=#{CGI.escape(HALF)}", FORM, "form", { "payload" => HALF } ],
    [ "order=#{"7" * 1001} #{"[" * 1_000_001}", FORM, "form", { "order" => "#{"7" * 1001} #{"[" * 1_000_001}" } ]
  ].each do |body, content_type, read_as, payload|
    test "#{body.inspect.truncate(30)} that came as #{content_type.inspect} is read as #{read_as}" do
      reading = Webhook::Reading.of(body, content_type)

      assert_equal [ read_as, payload ], [ reading.read_as, reading.payload ]
    end
  end

  [
    [ "", nil, 400, NOT_JSON ],
    [ " \n", TEXT, 400, NOT_JSON ],
    [ "hello", "application/json", 400, NOT_JSON ],
    [ "hello", "application/vnd.api+json; charset=utf-8", 400, NOT_JSON ],
    [ '{"a":1,}', FORM, 400, NOT_JSON ],
    [ "\"\xFF\"", nil, 400, "The body is not in UTF-8." ],
    [ "[" * 100 + "]" * 100, "application/json", 400, TOO_DEEP ],
    [ "[" * 100 + "]" * 100, FORM, 400, TOO_DEEP ],
    [ "payload=#{"[" * 100 + "]" * 100}", FORM, 400, TOO_DEEP ],
    [ "[-#{"7" * 1001}]", "application/json", 400, LONG_NUMBER ],
    [ "{\"a\":#{"7" * 1001}.5}", FORM, 400, LONG_NUMBER ],
    [ "[0.#{"7" * 2002}e-#{"7" * 1001}]", "application/json", 400, LONG_NUMBER ],
    [ "payload=[#{"7" * 1001}]", FORM, 400, LONG_NUMBER ],
    [ "{\"a\":#{"[" * 90}#{"7" * 1001}#{"]" * 90}}", "application/json", 400, TOO_DEEP ],
    [ "[#{"{}," * 1_000_000}{}]", "application/json", 400, "The JSON has more than 1,000,000 [ and {, which is more than postie reads." ],
    [ "[\"#{"[" * 1_000_001}\"]", "application/json", 400, "The JSON has more than 1,000,000 [ and {, which is more than postie reads." ],
    [ "[#{"7" * 1001}\"#{"\\\"" * 32_000}\\", "application/json", 400, NOT_JSON ],
    [ HALF, "application/json", 400, NOT_JSON ],
    [ "{\"a\":\"\\uD999#{"7" * 1000}\"}", nil, 400, NOT_JSON ],
    [ "a\0", TEXT, 400, "The body has a null character." ],
    [ "a=\0", FORM, 400, "The body has a null character." ],
    [ "a=%FF", FORM, 400, "The form is not in UTF-8." ],
    [ "a=%zz", FORM, 400, "The form has a % that stands for no character." ],
    [ "a=%4", FORM, 400, "The form has a % that stands for no character." ],
    [ "a=%%41", FORM, 400, "The form has a % that stands for no character." ],
    [ "%zz=1", FORM, 400, "The form has a % that stands for no character." ],
    [ "a&" * 4097 + "a=1", FORM, 400, "The form is too large. postie reads at most 4,096 fields." ],
    [ "<a/>", "Application/XML", 415, "The body came as application/xml. postie reads JSON, form fields and plain text." ],
    [ "a", "multipart/form-data; boundary=a", 415, "The body came as multipart/form-data. postie reads JSON, form fields and plain text." ]
  ].each do |body, content_type, status, reason|
    test "#{body.inspect.truncate(30)} that came as #{content_type.inspect} is unreadable. #{reason}" do
      assert_equal Webhook::Unreadable.new(status, reason), Webhook::Reading.of(body, content_type)
    end
  end

  # Other requests at the same time, or a slow CPU, take a regular expression over a large field past Regexp.timeout.
  test "a form is read however little time a regular expression has" do
    json = JSON.generate(Array.new(30_000) { |i| { "sku" => "SKU-#{i}", "note" => "Leave at the door" } })
    timeout, Regexp.timeout = Regexp.timeout, 0.001

    reading = Webhook::Reading.of("payload=#{CGI.escape(json)}", FORM)

    assert_equal [ "payload", json ], [ reading.read_as, reading.body ]
  ensure
    Regexp.timeout = timeout
  end

  test "whatever postie reads, however deep, fits in the envelope of an event" do
    [ "", "1", "{}" ].each do |inside|
      deepest = (1..110).map { |levels| "[" * levels + inside + "]" * levels }.select { Webhook::Reading.of(it, "application/json").is_a?(Webhook::Reading) }.last
      event = sources(:github).receive(Webhook.new(body: deepest))

      assert_includes event.envelope.to_json, deepest
    end
  end
end
