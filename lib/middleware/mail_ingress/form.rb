require "cgi/escape"
require "tempfile"

class MailIngress
  # A form of a mail service, read a piece at a time. The short fields that postie needs stay in memory. Of a mail, it notes only
  # where it is in the request, and reads it again when the signature is right, so the form of a stranger costs a piece of memory
  # and no copy on disk, however long it is. Rack and Rails would hold all of it, and a few at once fill the memory of a small
  # server.
  class Form
    PIECE = 64 * 1024 # bytes read at a time
    LONGEST_HEAD = 4096 # bytes of the head of a part
    LONGEST_NAME = 64 # bytes of a name. The ones that postie needs are shorter.

    # The last of each needed field. A mail is the range of its bytes in the request.
    attr_reader :fields

    # A form with parts has a boundary.
    def initialize(bytes, boundary = nil)
      @left, @boundary = bytes, boundary
      @fields, @read = {}, 0
      @piece, @scratch, @spare, @carry = "".b, "".b, "".b, "".b
    end

    # Puma keeps a long request in a file, where postie can go back to a mail. Another input goes to a file first.
    def read(input)
      @input = input.nil? || input.respond_to?(:seek) ? input : spooled(input)
      @start = @input&.pos

      @boundary ? read_parts : read_pairs
    end

    # The fields for Rack, with the mail read again, or without the mail.
    def pairs(mail:)
      @fields.filter_map do |name, value|
        if value.is_a?(String)
          [ name, value ]
        elsif mail
          [ name, utf8(String.new(capacity: value.size).tap { |all| each_piece_of(value) { all << it } }) ]
        end
      end
    end

    # Each name and each value in the order of the names, a piece at a time. A piece of a mail is in the same string each time.
    def each_piece_by_name(&)
      @fields.sort_by(&:first).each do |name, value|
        yield name
        value.is_a?(String) ? yield(value) : each_piece_of(value, &)
      end
    end

    def close
      @spool&.close!
    end

    private
      # As String#split("&", MOST_FIELDS) and then split("=", 2), with the value unescaped. The last field has what is left.
      def read_pairs
        count, name, value = 1, "".b, false

        while (piece = more)
          at, base = 0, @read - piece.bytesize
          while at < piece.bytesize
            ends = (piece.byteindex("&", at) if count < MOST_FIELDS)
            stop = ends || piece.bytesize

            if value
              unescape(copy(piece, at, stop)) { add it } if wanted?
            elsif (equals = piece.byteindex("=", at)) && equals < stop
              start name << copy(piece, at, [ equals, at + room(name) ].min), at: base + equals + 1
              value, at = true, equals + 1
              next
            else
              name << copy(piece, at, [ stop, at + room(name) ].min)
            end
            break unless ends

            finish_escaped at: base + ends if value
            count, name, value, at = count + 1, "".b, false, ends + 1
          end
        end

        finish_escaped at: @read if value
      end

      # As "\r\n#{form}".split("\r\n--#{boundary}", MOST_FIELDS), with each part split at its first blank line into a head with
      # a name and a value. A part without a blank line is no field, and the last part has what is left.
      def read_parts
        delimiter = "\r\n--#{@boundary}".b
        buffer, at, count, value, ended = "\r\n".b, 0, 1, false, false

        loop do
          base = @read - buffer.bytesize # where the buffer starts in the request, after the "\r\n" that comes first
          ends = (buffer.byteindex(delimiter, at) if count < MOST_FIELDS)

          if value
            stop = ends || (ended || count >= MOST_FIELDS ? buffer.bytesize : [ buffer.bytesize - delimiter.bytesize + 1, at ].max)
            add copy(buffer, at, stop) if wanted?
            at = stop

            if ends
              finish at: base + ends
              count, value, at = count + 1, false, ends + delimiter.bytesize
              next
            end
          else
            blank = buffer.byteindex("\r\n\r\n", at)
            blank = nil if blank && (blank - at > LONGEST_HEAD || ends && ends < blank + 4)

            # A part can end right after its blank line, and its value is no value then.
            if blank && (ends || ended || count >= MOST_FIELDS || buffer.bytesize >= blank + 2 + delimiter.bytesize)
              start buffer.byteslice(at, blank - at)[/\bname="?([\w-]+)/n, 1], at: base + blank + 4
              value, at = true, blank + 4
              next
            elsif ends
              count, at = count + 1, ends + delimiter.bytesize
              next
            elsif !blank && buffer.bytesize - at >= LONGEST_HEAD + 4
              start nil, at: nil
              value = true
              next
            end
          end
          break if ended

          piece = more
          ended = piece.nil?
          buffer, @spare = @spare.bytesplice(0.., buffer, at...buffer.bytesize) << piece.to_s, buffer
          at = 0
        end

        finish at: @read if value
      end

      # Into the same string each time, so a long form leaves no garbage for Ruby to collect. Ruby shares the bytes of a string
      # that loses bytes at its start, or gets none there, with a copy that only it collects. So the buffer of a form with
      # parts moves what is left to a second string, and the carry of a value goes before a piece only when there is one.
      def more
        return if @left <= 0 || !@input&.read([ PIECE, @left ].min, @piece)

        @left -= @piece.bytesize
        @read += @piece.bytesize
        @piece
      end

      # Bytes of a piece, in the same string each time. A slice of the piece would keep all of it until Ruby collects garbage.
      def copy(piece, from, to)
        @scratch.bytesplice(0.., piece, from...to)
      end

      # Of a name that is longer than any that postie needs, it keeps enough to know that.
      def room(name)
        [ LONGEST_NAME + 1 - name.bytesize, 0 ].max
      end

      # A short field that postie needs goes to memory, and of a mail it notes where it starts.
      def start(name, at:)
        @name, @carry = name, "".b
        @value =
          if MAILS.include?(name)
            at
          elsif FIELDS.include?(name)
            "".b
          end
      end

      # Whether postie keeps the bytes of a value, so that it copies none of one that it drops.
      def wanted?
        @value.is_a?(String) && @value.bytesize <= LONGEST_FIELD
      end

      def add(bytes)
        @value << bytes
      end

      def finish(at:)
        if @value.is_a?(String)
          @fields[@name] = utf8(@value) if @value.bytesize <= LONGEST_FIELD
        elsif @value
          @fields[@name] = @value...at
        end
      end

      def finish_escaped(at:)
        unescape("".b, last: true) { add it } if wanted?
        finish at:
      end

      # A mail as the controller gets it, a piece at a time.
      def each_piece_of(range, &)
        @input.seek(@start + range.begin)
        left, @carry = range.size, "".b

        while left.positive? && @input.read([ PIECE, left ].min, @piece)
          left -= @piece.bytesize
          @boundary ? yield(@piece) : unescape(@piece, &)
        end
        unescape("".b, last: true, &) unless @boundary
      end

      # As CGI.unescape, for a value that comes in pieces, where a %XX can lie across two. It changes the piece.
      def unescape(escaped, last: false)
        escaped.prepend(@carry) unless @carry.empty?
        cut = (escaped.byteindex("%", [ escaped.bytesize - 2, 0 ].max) unless last)
        @carry = cut ? escaped.byteslice(cut..) : "".b
        escaped.bytesplice(cut.., "") if cut
        return if escaped.empty?
        return yield escaped unless escaped.byteindex("%") || escaped.byteindex("+")

        unescaped = CGI.unescape(escaped, Encoding::BINARY)
        yield unescaped
        unescaped.clear # Ruby gives back the memory of a cleared string at once, and not only when it collects garbage.
      end

      # As Rack, and CGI.unescape, which keeps a value binary that is no UTF-8.
      def utf8(value)
        value.force_encoding(Encoding::UTF_8)
        @boundary || value.valid_encoding? ? value : value.force_encoding(Encoding::BINARY)
      end

      def spooled(input)
        @spool = Tempfile.new("form", binmode: true)
        IO.copy_stream(input, @spool, @left)
        @spool.rewind
        @spool
      end
  end
end
