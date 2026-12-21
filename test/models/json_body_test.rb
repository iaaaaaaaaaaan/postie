require "test_helper"

# What postie decides about a body before its parse must never disagree with the parse of the body itself: a body that it
# takes must parse, and a body that it refuses must not, or must have what it was refused for. Random bodies find what
# examples miss, with the pieces that broke this before: long runs of digits, escapes, and strings that never end.
class JsonBodyTest < ActiveSupport::TestCase
  PIECES = [ "\\u", "\\ud801", "\\uD999", "\\uDC00", "\\u0037", "\\u00", "\\\\", "\\\"", "\\", "\"", "\\n", "[", "]", "{", "}", ",", ":",
    "-", ".", "e", "E+", "0", " ", "\n", "é", "x", "ab" ].freeze
  RUNS = [ 1, 3, 4, 5, 999, 1_000, 1_001, 1_002, 1_005, 2_003 ].freeze
  FORM = Webhook::Reading::FORM

  EXCESS = {
    invalid: nil,
    deep: "The JSON has more than #{JsonBody::DEEPEST} levels inside each other, which is all that postie reads.",
    long: "The JSON has a number of more than 1,000 digits, which is more than postie reads."
  }.freeze

  test "a body is JSON for postie exactly when it parses and has no number of more than 1,000 digits" do
    each_body(3_000) do |body|
      reading = Webhook::Reading.new("json", body)
      verdict = verdict_of(body)

      assert_equal verdict == :fine, reading.json?, "#{verdict}: #{body.inspect.truncate(400)}"
      assert_equal EXCESS[verdict].inspect, reading.excess.inspect, body.inspect.truncate(400) unless verdict == :fine
    end
  end

  test "every body ends as a reading whose payload parses, or as a refusal, in every way that it can come" do
    each_body(1_000) do |body|
      { "application/json" => body, nil => body, "text/plain" => body, FORM => "payload=#{CGI.escape(body)}", "#{FORM} field" => "order=#{CGI.escape(body)}" }.each do |type, sent|
        reading = Webhook::Reading.of(sent, type&.delete_suffix(" field"))

        if reading.is_a?(Webhook::Reading)
          assert reading.json?, "#{type}: #{body.inspect.truncate(400)}"
          parses reading, "#{type}: #{body.inspect.truncate(400)}"
        else
          assert_kind_of Webhook::Unreadable, reading
        end
      end
    end
  end

  test "every watched item becomes an event" do
    source = sources(:shop)

    each_body(200) do |body, random|
      item = { "id" => random.rand(1_000), "text" => body, "number" => random.rand(10**random.rand(1..1_100)), "list" => [ body[0, 20] ] }
      event = source.add(Watch::Item.new("1", JSON.generate(item)))

      assert event.persisted?, body.inspect.truncate(400)
      parses event, body.inspect.truncate(400)
    end
  end

  private
    def parses(body, message)
      body.payload
    rescue JSON::ParserError => error
      flunk "#{error.class} for #{message}"
    end

    def each_body(count)
      random = Random.new(Minitest.seed)
      count.times { yield body(random), random }
    end

    # What the parse of the body itself says.
    def verdict_of(body)
      JSON.parse(body, allow_duplicate_key: true, max_nesting: JsonBody::DEEPEST)
      long_number?(body) ? :long : :fine
    rescue JSON::NestingError
      :deep
    rescue JSON::ParserError
      :invalid
    end

    # In a body that parses, a run of digits outside of strings is part of a number. A step at a time, slow and plain.
    def long_number?(body)
      string = escaped = false
      run = 0

      body.each_char do |char|
        if string
          if escaped then escaped = false
          elsif char == "\\" then escaped = true
          elsif char == '"' then string = false
          end
        elsif char == '"'
          string, run = true, 0
        elsif char.between?("0", "9")
          return true if (run += 1) > JsonBody::LONGEST_NUMBER
        else
          run = 0
        end
      end
      false
    end

    def body(random)
      text = random.rand < 0.15 ? "#{"[" * random.rand(85..95)}#{value(random, 0)}#{"]" * random.rand(85..95)}" : value(random, 0)
      random.rand(3).times { text = mutate(text, random) } if random.rand < 0.4
      text
    end

    def value(random, depth)
      case random.rand(depth > 3 ? 3 : 6)
      when 0 then number(random)
      when 1 then string(random)
      when 2 then %w[ true false null ].sample(random:)
      when 3, 4 then "[#{Array.new(random.rand(4)) { value(random, depth + 1) }.join(",")}]"
      else "{#{Array.new(random.rand(4)) { "#{string(random)}:#{value(random, depth + 1)}" }.join(",")}}"
      end
    end

    def number(random)
      number = [ digits(random), "0", "-#{digits(random)}" ].sample(random:)
      number += ".#{digits(random)}" if random.rand < 0.3
      number += "#{%w[ e E e+ e- ].sample(random:)}#{digits(random)}" if random.rand < 0.2
      number
    end

    def string(random)
      %("#{Array.new(random.rand(5)) { random.rand < 0.4 ? digits(random) : PIECES.sample(random:) }.join}")
    end

    def digits(random)
      count = RUNS.sample(random:)
      random.rand < 0.5 ? "7" * count : Array.new(count) { random.rand(10) }.join
    end

    def mutate(text, random)
      at = random.rand(text.size + 1)

      case random.rand(3)
      when 0 then text.dup.insert(at, PIECES.sample(random:))
      when 1 then text[0...at] + text[(at + 1)..].to_s
      else text[0...at]
      end
    end
end
