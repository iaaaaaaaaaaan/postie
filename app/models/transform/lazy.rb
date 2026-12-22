# A large event in the process of its transform, Transform::Sandbox. QuickJS gets only what the transform reads of the event,
# and this keeps the rest, and writes it where the transform sends it as QuickJS would have. A tree of the whole event in
# QuickJS takes up to 10 times its size, more with text outside Latin-1, and what a transform reads fits in far less.
#
# A flow of steps names each value that it reads, and how: whole, as text, by its first characters, by some of its keys, or
# item by item. It gets an event with only those. A large value that it only writes out as text, to a kind that sends the
# text uncut, is a mark in QuickJS, and this writes the text in its place after the run.
#
# Code reads the event through the objects of lazy.js, which ask this for one level of an object, one page of a list, or one
# long text, when code first reads it. A part of the event that code sends as the body of such a kind, unchanged, comes back
# as a reference, and this writes it out.
#
# It uses nothing of Rails, since it runs in a process without it, as Transform::Engine does.
module Transform
  class Lazy
    # A number that can be past the largest double, which Ruby reads as Infinity and the envelope has as null.
    NOT_FINITE = /[eE]\+?\d{3}|\d{309}/
    LONG = 64 * 1024 # bytes of a text, from which it can be a mark, and code gets it by itself
    SMALL = 64 # values, at most, in a part of the event that code gets whole, with no text of more than SHORT bytes
    SHORT = 1024
    INDEX = /\A(?:0|[1-9]\d*)\z/ # a key that JavaScript lists first, in the order of numbers, up to LAST_INDEX
    LAST_INDEX = 2**32 - 2
    SAFE = 2**53 # an integer that JavaScript keeps exactly

    # Reads the event, which follows the line of the call, and writes a line that says what came of the transform, then
    # its JSON, if any, and a newline.
    def self.serve(engine, run, input, output)
      result = new(input.read.force_encoding(Encoding::UTF_8)).run(engine, **run)
      json = result.delete(:json)
      output.write(JSON.generate(result.merge(bytes: json&.bytesize)), "\n")
      output.write(json, "\n") if json
      output.flush
    end

    def initialize(envelope)
      @nodes = [ JSON.parse(envelope, allow_duplicate_key: true) ]
      finite(@nodes[0]) if envelope.match?(NOT_FINITE)
      @mark = "postie-#{Random.bytes(8).unpack1("H*")}" # in no event, and the same in JSON as in text
      @placed = []
    end

    # What Transform::Engine#call gives for postieRun. `uncut` says whether the kind sends text as the transform writes it.
    def run(engine, kind:, transform:, nonce:, people:, line:, uncut:)
      flow = JSON.parse(transform)

      if flow.is_a?(Hash) && flow["mode"] == "javascript"
        functions = { "postieLevel" => method(:level), "postiePage" => method(:page), "postieText" => method(:long_text) }
        engine.call("postieRunLazy", kind, transform, nonce, people, line, (@mark if uncut), functions:).tap { it[:json] &&= referred(it[:json]) }
      else
        input, moved = projected(flow.is_a?(Hash) ? flow : {}, uncut)
        engine.call("postieRun", kind, moved || transform, input, nonce, people, line).tap { it[:json] &&= filled(it[:json]) }
      end
    end

    # What JSON.stringify of QuickJS writes for a value that JSON.parse made. Keys that are indexes come first, in their
    # order, and a number has the shortest digits that read back, as ECMAScript says. With a limit, it stops past so many bytes.
    def self.json(value, out = +"", limit = nil)
      throw :enough, out if limit && out.bytesize >= limit

      case value
      when Hash
        out << "{"
        ordered_keys(value).each_with_index do |key, i|
          out << "," if i > 0
          out << JSON.generate(key) << ":"
          json(value[key], out, limit)
        end
        out << "}"
      when Array
        out << "["
        value.each_with_index do |item, i|
          out << "," if i > 0
          json(item, out, limit)
        end
        out << "]"
      when String then out << JSON.generate(value)
      when Integer then out << (value.abs < SAFE ? value.to_s : number(value.to_f))
      when Float then out << number(value)
      when true, false then out << value.to_s
      else out << "null"
      end
    end

    # What text() of core.js gives for a value.
    def self.text(value)
      case value
      when nil then ""
      when String then value
      when true, false then value.to_s
      else json(value)
      end
    end

    # The first n characters of the text of a value, without the rest.
    def self.first(value, n)
      text = value.is_a?(Hash) || value.is_a?(Array) ? catch(:enough) { json(value, +"", 4 * n + 4) } : text(value)
      text[0, n]
    end

    # Number::toString of ECMAScript, from the shortest digits, which Ruby finds too.
    def self.number(float)
      return "null" unless float.finite?
      return "0" if float.zero?

      mantissa, exponent = float.abs.to_s.split("e")
      whole, fraction = mantissa.split(".")
      digits = whole + fraction.to_s
      point = whole.size + exponent.to_i
      zeros = digits[/\A0*/].size
      digits, point = digits[zeros..].sub(/0+\z/, ""), point - zeros
      k, n = digits.size, point
      text =
        if k <= n && n <= 21 then digits + "0" * (n - k)
        elsif 0 < n && n <= 21 then "#{digits[0, n]}.#{digits[n..]}"
        elsif -6 < n && n <= 0 then "0.#{"0" * -n}#{digits}"
        else "#{digits[0]}#{".#{digits[1..]}" if k > 1}e#{n > 0 ? "+" : "-"}#{(n - 1).abs}"
        end
      float.negative? ? "-#{text}" : text
    end

    def self.ordered_keys(hash)
      keys = hash.keys
      return keys unless keys.any? { index?(it) }

      indexes, others = keys.partition { index?(it) }
      indexes.sort_by(&:to_i) + others
    end

    def self.index?(key) = key.match?(INDEX) && key.to_i <= LAST_INDEX

    private
      def finite(value)
        case value
        when Hash then value.each { |key, item| item.is_a?(Float) && !item.finite? ? value[key] = nil : finite(item) }
        when Array then value.each_with_index { |item, i| item.is_a?(Float) && !item.finite? ? value[i] = nil : finite(item) }
        end
      end

      # One level of an object of the event, as lazy.js reads it: its keys and values, where each large part is a node,
      # which lazy.js asks for when code reads it.
      def level(id) = entries(@nodes.fetch(Integer(id)).to_a) { |(key, value)| [ [ key, value ], value ] }

      def page(id, from, count) = entries(Array(@nodes.fetch(Integer(id))[Integer(from), Integer(count)])) { [ it, it ] }

      # A long text by itself, which QuickJS holds once, where JSON would make it hold the text twice while it parses it.
      def long_text(id) = @nodes.fetch(Integer(id))

      # { values:, stubs: { index => [ id, "a", "o" or "s", length ] } }, with nil in values where a stub is.
      def entries(list)
        values, stubs = [], {}
        list.each_with_index do |item, i|
          shown, value = yield(item)
          if (kind = apart(value))
            @nodes << value
            stubs[i] = [ @nodes.size - 1, kind, value.is_a?(Array) ? value.size : 0 ]
            shown = shown.equal?(value) ? nil : [ shown[0], nil ]
          end
          values << shown
        end
        JSON.generate({ values:, stubs: })
      end

      # Whether lazy.js asks for a value by itself, when code reads it: a large list as "a", a large object as "o", and a
      # long text as "s".
      def apart(value)
        case value
        when Array then "a" unless small?(value)
        when Hash then "o" unless small?(value)
        when String then "s" if value.bytesize >= LONG
        end
      end

      def small?(value)
        budget = SMALL
        stack = [ value ]
        while (item = stack.pop)
          return false if (budget -= 1).negative?

          case item
          when Hash then stack.concat(item.values)
          when Array then stack.concat(item)
          when String then return false if item.bytesize > SHORT
          end
        end
        true
      end

      # The result of code, with each reference to a part of the event written out.
      def referred(json)
        json.include?(@mark) ? json.gsub(/\{"#{@mark}":(\d+)\}/) { self.class.json(@nodes[$1.to_i]) } : json
      end

      # What a flow reads of a value, and of the values in it.
      class Reads
        attr_accessor :whole, :text, :first, :items, :moved
        attr_reader :kids

        def initialize
          @kids, @whole, @text, @first, @items, @moved = {}, false, false, nil, nil, false
        end

        def at(path) = path.to_s.split(".").reject(&:empty?).reduce(self) { |reads, key| reads.kids[key] ||= Reads.new }

        def parts? = kids.any? || !items.nil?
      end

      # The event with what the flow reads of it, as JSON, and the flow to run on it when some of its First characters
      # had to move.
      def projected(flow, uncut)
        reads, firsts = Reads.new, {}
        collect(flow["steps"], reads, uncut)
        reads.at(flow["thread"]).whole = true if flow["thread"].is_a?(String)
        %w[ headers event source ].each { reads.at(it).whole = true } # a destination tells the source by its headers

        steps = move(flow["steps"], reads, firsts)
        input = project(@nodes[0], reads, uncut)
        firsts.each_value { |key, text| input[key] = text }
        [ JSON.generate(input), (JSON.generate(flow.merge("steps" => steps)) if firsts.any?) ]
      end

      # Every value that a flow reads, in the scope where it reads it: the event, or an item of a For each. A field of
      # a Send other than the body gets no mark, since the destination reads it as text.
      def collect(x, scope, marks)
        case x
        when Array then x.each { collect(it, scope, marks) }
        when Hash
          if x["type"] == "send" && x["fields"].is_a?(Hash)
            x["fields"].each { |name, parts| collect(parts, scope, marks && name == "body") }
          elsif x["t"] == "each" && x["list"].is_a?(Hash) && x["list"]["fns"] == []
            reads = scope.at(x["list"]["path"])
            collect(x["parts"], reads.items ||= Reads.new, marks)
          elsif x["t"] == "each"
            collect(x["list"], scope, marks) # the items of a value through formats are in all of it
          elsif x["t"] == "value" && x["value"].is_a?(Hash) && x["value"]["fns"] == []
            reads = scope.at(x["value"]["path"])
            marks ? reads.text = true : reads.whole = true
          elsif x["path"].is_a?(String) && x["fns"].is_a?(Array)
            read_through(x, scope, marks)
          else
            x.each_value { collect(it, scope, marks) }
          end
        end
      end

      # A value through formats. Only First characters, as the first of them, needs less than all of it.
      def read_through(value, scope, marks)
        fns, reads = value["fns"], scope.at(value["path"])

        if (n = first_n(fns.first))
          reads.first = [ reads.first.to_i, n ].max
          collect(fns.drop(1), scope, marks)
        else
          reads.whole = true
          collect(fns, scope, marks)
        end
      end

      # The n of First characters, as chars() of core.js has it, when Ruby reads it the same.
      def first_n(fn)
        return unless fn.is_a?(Hash) && fn["fn"] == "first"

        n = fn["n"]
        n = n.to_f if n.is_a?(String) && n.match?(/\A\s*\d+(\.\d+)?\s*\z/)
        n.floor if n.is_a?(Numeric) && n.finite? && n >= 1
      end

      # A value that the flow reads by its First characters and also in another way cannot be both a text and the value
      # in QuickJS. Its first characters go under a key of their own in the event, and the flow reads them there. Only
      # the event has such keys, so this changes no value that an item of a For each reads.
      def move(x, reads, firsts)
        case x
        when Array then x.map { move(it, reads, firsts) }
        when Hash
          if x["t"] == "each" && x["list"].is_a?(Hash)
            x.merge("list" => move(x["list"], reads, firsts))
          elsif x["path"].is_a?(String) && x["fns"].is_a?(Array) && (key = moved_first(x["path"], x["fns"], reads, firsts))
            x.merge("path" => key, "fns" => move(x["fns"], reads, firsts))
          else
            x.transform_values { move(it, reads, firsts) }
          end
        else x
        end
      end

      def moved_first(path, fns, reads, firsts)
        return unless first_n(fns.first)
        return firsts[path][0] if firsts[path]

        at, value = reads, @nodes[0]
        path.split(".").reject(&:empty?).each do |key|
          return if at.whole || at.text || !(at = at.kids[key])

          value = case value
          when Hash then value.fetch(key) { return }
          when Array then key.match?(INDEX) && key.to_i < value.size ? value[key.to_i] : (return)
          else return
          end
        end
        return if at.whole || !(at.text || at.parts?)

        at.moved = true
        firsts[path] = [ "#{@mark}-first-#{firsts.size}", self.class.first(value, at.first) ]
        firsts[path][0]
      end

      def project(value, reads, uncut)
        return value if reads.whole
        return self.class.first(value, reads.first) if reads.first && !reads.text && !reads.parts?
        return value if reads.first && !reads.moved # in an item, read by its first characters and in another way
        return marked(value, uncut) if reads.text && !reads.parts?
        return value if reads.text # read as text, and by its parts

        case value
        when Array
          if reads.items
            value.each_with_index.map { |item, i| merge(project(item, reads.items, uncut), (kid = reads.kids[i.to_s]) && project(item, kid, uncut)) }
          else
            read = reads.kids.keys.grep(INDEX).map(&:to_i).select { it < value.size }
            length = reads.kids.key?("length") ? value.size : (read.max.to_i + 1 if read.any?).to_i
            Array.new(length) { |i| (kid = reads.kids[i.to_s]) && project(value[i], kid, uncut) }
          end
        when Hash
          own = reads.kids.each_with_object({}) { |(key, kid), out| out[key] = project(value[key], kid, uncut) if value.key?(key) }
          reads.items ? merge(own, project(value, reads.items, uncut)) : own
        # A flow finds no key in a text, so any text can stand for one that it reads only by keys. For each takes a text as
        # its one item.
        when String then reads.items ? project(value, reads.items, uncut) : ""
        else value
        end
      end

      def merge(a, b)
        return a if b.nil?
        return b if a.nil?
        return a.merge(b) { |_, x, y| merge(x, y) } if a.is_a?(Hash) && b.is_a?(Hash)

        b
      end

      # A value that the flow only writes out as text, whole, which this writes in the field after the run. A text needs
      # a letter or digit, since a destination refuses a body of only spaces, which the mark would hide.
      def marked(value, uncut)
        large = value.is_a?(Hash) || value.is_a?(Array) ? !small?(value) : value.is_a?(String) && value.bytesize >= LONG && value.match?(/[[:alnum:]]/)
        return value unless uncut && large

        @placed << value
        "#{@mark}-#{@placed.size - 1}-"
      end

      # The result of a flow, with the text of each marked value in its place, written as JSON.
      def filled(json)
        return json if @placed.empty?

        json.gsub(/#{@mark}-(\d+)-/) { JSON.generate(self.class.text(@placed[$1.to_i]))[1...-1] }
      end
  end
end
