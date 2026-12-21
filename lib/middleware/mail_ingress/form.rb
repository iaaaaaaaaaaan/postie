require "cgi/escape"
require "tempfile"

class MailIngress
  # A form of a mail service, read a piece at a time. The fields that postie needs and that are short stay in memory, and the
  # mail goes to a file, so the form of a stranger costs a piece of memory, however long it is. Rack and Rails would hold all of
  # it, and a few at once fill the memory of a small server.
  class Form
    PIECE = 64 * 1024 # bytes read at a time
    LONGEST_HEAD = 4096 # bytes of the head of a part
    LONGEST_NAME = 64 # bytes of a name. The ones that postie needs are shorter.

    # The last of each needed field, with the mail in a file.
    attr_reader :fields

    # A form with parts has a boundary.
    def initialize(bytes, boundary = nil)
      @left, @boundary = bytes, boundary
      @fields, @files, @carry = {}, {}, "".b
    end

    def read(input)
      @input = input
      @boundary ? read_parts : read_pairs
    end

    # The fields for Rack, with the mail read from its file, or without the mail.
    def pairs(mail:)
      @fields.filter_map do |name, value|
        if value.is_a?(String)
          [ name, value ]
        elsif mail
          value.rewind
          [ name, utf8(value.read) ]
        end
      end
    end

    # Each name and each value in the order of the names, a piece at a time. A piece of a mail is the same string each time.
    def each_piece_by_name
      piece = "".b

      @fields.sort_by(&:first).each do |name, value|
        yield name

        if value.is_a?(String)
          yield value
        else
          value.rewind
          yield piece while value.read(PIECE, piece)
        end
      end
    end

    def close
      @files.each_value(&:close!)
    end

    private
      # As String#split("&", MOST_FIELDS) and then split("=", 2), with the value unescaped. The last field has what is left.
      def read_pairs
        count, name, value = 1, "".b, false

        while (piece = more)
          at = 0
          while at < piece.bytesize
            ends = (piece.byteindex("&", at) if count < MOST_FIELDS)
            stop = ends || piece.bytesize

            if value
              unescape piece.byteslice(at, stop - at) if wanted?
            elsif (equals = piece.byteindex("=", at)) && equals < stop
              start name << piece.byteslice(at, equals - at)
              value, at = true, equals + 1
              next
            elsif name.bytesize <= LONGEST_NAME
              name << piece.byteslice(at, stop - at)
            end
            break unless ends

            finish_escaped if value
            count, name, value, at = count + 1, "".b, false, ends + 1
          end
        end

        finish_escaped if value
      end

      # As "\r\n#{form}".split("\r\n--#{boundary}", MOST_FIELDS), with each part split at its first blank line into a head with
      # a name and a value. A part without a blank line is no field, and the last part has what is left.
      def read_parts
        delimiter = "\r\n--#{@boundary}".b
        buffer, at, count, value, ended = "\r\n".b, 0, 1, false, false

        loop do
          ends = (buffer.byteindex(delimiter, at) if count < MOST_FIELDS)

          if value
            stop = ends || (ended || count >= MOST_FIELDS ? buffer.bytesize : [ buffer.bytesize - delimiter.bytesize + 1, at ].max)
            add buffer.byteslice(at, stop - at) if wanted?
            at = stop

            if ends
              finish
              count, value, at = count + 1, false, ends + delimiter.bytesize
              next
            end
          else
            blank = buffer.byteindex("\r\n\r\n", at)
            blank = nil if blank && (blank - at > LONGEST_HEAD || ends && ends < blank + 4)

            # A part can end right after its blank line, and its value is no value then.
            if blank && (ends || ended || count >= MOST_FIELDS || buffer.bytesize >= blank + 2 + delimiter.bytesize)
              start buffer.byteslice(at, blank - at)[/\bname="?([\w-]+)/n, 1]
              value, at = true, blank + 4
              next
            elsif ends
              count, at = count + 1, ends + delimiter.bytesize
              next
            elsif !blank && buffer.bytesize - at >= LONGEST_HEAD + 4
              start nil
              value = true
              next
            end
          end
          break if ended

          piece = more
          ended = piece.nil?
          buffer.bytesplice(0, at, "") << piece.to_s
          at = 0
        end

        finish if value
      end

      # Into the same string each time, so a long form leaves no garbage for Ruby to collect.
      def more
        return if @left <= 0 || !@input&.read([ PIECE, @left ].min, @piece ||= "".b)

        @left -= @piece.bytesize
        @piece
      end

      # A mail goes to a file of its own, and another field of the name in its place.
      def start(name)
        @name = name
        @value =
          if MAILS.include?(name)
            (@files[name] ||= Tempfile.new("mail", binmode: true)).tap { it.rewind; it.truncate(0) }
          elsif FIELDS.include?(name)
            "".b
          end
      end

      # Whether a value goes anywhere, so that postie makes no copy of a value that it drops.
      def wanted?
        @value.is_a?(String) ? @value.bytesize <= LONGEST_FIELD : @value
      end

      def add(bytes)
        @value.is_a?(String) ? @value << bytes : @value.write(bytes)
      end

      def finish
        if @value.is_a?(String)
          @fields[@name] = utf8(@value) if @value.bytesize <= LONGEST_FIELD
        elsif @value
          @fields[@name] = @value
        end
      end

      # As Rack, and CGI.unescape, which keeps a value binary that is no UTF-8.
      def utf8(value)
        value.force_encoding(Encoding::UTF_8)
        @boundary || value.valid_encoding? ? value : value.force_encoding(Encoding::BINARY)
      end

      # As CGI.unescape, for a value that comes in pieces. A %XX can lie across two of them.
      def unescape(escaped)
        escaped = @carry + escaped unless @carry.empty?
        cut = escaped.byteindex("%", [ escaped.bytesize - 2, 0 ].max) || escaped.bytesize
        @carry = escaped.byteslice(cut..)
        add CGI.unescape(escaped.byteslice(0, cut), Encoding::BINARY)
      end

      def finish_escaped
        add CGI.unescape(@carry, Encoding::BINARY) if wanted?
        @carry = "".b
        finish
      end
  end
end
