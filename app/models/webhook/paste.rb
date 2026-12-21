# What a person pastes to make an event: a JSON body, or a curl command that sends a body. postie reads a command as a
# shell splits it into words, and never runs it: it reads no file, visits no URL and asks the shell for no variable.
class Webhook::Paste
  # As much as a form can bring, even when each character of it takes six bytes there. See BodyLimit.
  MAX_SIZE = 64.kilobytes
  TOO_LARGE = "The paste is larger than #{MAX_SIZE / 1.kilobyte} KB. A larger body has to come to the URL."

  # A word of the command, and whether the shell would put something of its own into it, such as $TOKEN.
  Word = Data.define(:text, :expansion)

  # What a shell would put into a word that is not in single quotes.
  EXPANSION = /\$(\{?\w+\}?|\()|`/
  # A word ends at a space, or where the shell would start another command or a redirection.
  WORD_END = /[ \t\r\n]|[|&;<>]/
  # A line that a shell, Windows or PowerShell goes on with on the next.
  CONTINUATION = /[\\^`][ \t]*\r?\n/

  # The options of curl that take a value, as the next word or the rest of their own. The others take none.
  VALUED = %w[
    -X --request -H --header -d --data --data-ascii --data-binary --data-raw --data-urlencode --json -F --form --form-string
    -u --user -A --user-agent -e --referer -b --cookie -c --cookie-jar -o --output -m --max-time --connect-timeout --retry
    --retry-delay --retry-max-time -w --write-out -x --proxy -U --proxy-user -E --cert --key --cacert --capath -r --range
    -T --upload-file --resolve --connect-to --interface --limit-rate -y --speed-time -Y --speed-limit -K --config --url
    --unix-socket --oauth2-bearer --aws-sigv4 --variable --max-filesize --cert-type --key-type --pass --local-port --proto
    -z --time-cond --trace --trace-ascii --stderr -D --dump-header -t --telnet-option -P --ftp-port -Q --quote
  ].to_set
  # How curl sends what each of these says, and the content type that it gives it.
  BODIES = {
    "-d" => :data, "--data" => :data, "--data-ascii" => :data, "--data-binary" => :data, "--data-raw" => :raw,
    "--data-urlencode" => :encoded, "--json" => :json
  }.freeze
  # What curl would send, but HooksController never keeps.
  SKIPPED_HEADERS = %w[ authorization proxy-authorization cookie ]

  def self.read(text, url:)
    new(text, url).read
  end

  def initialize(text, url)
    # A form sends each line break as two characters. A prompt can come along with a command.
    @text, @url = text.to_s.delete_prefix("\uFEFF").gsub("\r\n", "\n").strip.sub(/\A[$%>][ \t]+(?=curl\b)/, ""), url
  end

  # A Webhook as the sender would send it to url, or a Webhook::Unreadable with the reason why there is none.
  def read
    if @text.empty?
      unreadable "Paste a JSON body or a curl command first."
    elsif @text.bytesize > MAX_SIZE
      unreadable TOO_LARGE, status: 413
    elsif @text.match?(/\Acurl(\.exe)?(\s|\z)/)
      command
    elsif (reading = Webhook::Reading.new("json", @text)).json?
      webhook body: @text, headers: { "content-type" => "application/json" }
    elsif @text.match?(/\A[\[{"]/)
      unreadable "That is not JSON: #{reading.excess || parse_error}."
    else
      unreadable "That is neither JSON nor a curl command."
    end
  end

  private
    def webhook(body:, headers:, request_method: "POST", query: "")
      Webhook.new(
        request_method:, url: [ @url, query.presence ].compact.join("?"), query_string: query,
        headers: { **headers, "content-length" => body.bytesize.to_s }, body:
      )
    end

    def unreadable(reason, status: 422)
      Webhook::Unreadable.new(status, reason)
    end

    def parse_error
      JSON.parse(@text)
    rescue JSON::ParserError => error
      error.message.delete_suffix(".")
    end

    # What a curl command sends, as curl sends it.
    def command
      words = split(@text.gsub(CONTINUATION, " ")) or return unreadable("A quote in this command has no end.")
      unless words.all? { it.text.valid_encoding? && !it.text.include?("\0") }
        return unreadable("This command has a null character, or a byte that is no text in UTF-8. Write the text itself.")
      end
      request_method, get, url, headers, bodies = nil, false, nil, {}, []

      options(words.drop(1)) do |option, word|
        case option
        when "-X", "--request" then request_method = word.text
        when "-G", "--get" then get = true
        when "-A", "--user-agent" then headers["user-agent"] = word
        when "-H", "--header" then header(word, headers) or return unreadable(file_words(word.text.delete_prefix("@")))
        when "--url", nil then url ||= word
        when *BODIES.keys then bodies << [ BODIES.fetch(option), word ]
        when "-F", "--form", "--form-string" then return unreadable("This command sends a form with files in it, which postie does not read. Paste the JSON that the sender sends.")
        when "-T", "--upload-file" then return unreadable(file_words(word.text))
        end
      end
      return unreadable("This curl command sends no body. Paste one that sends JSON with -d or --json, or paste the JSON itself.") if bodies.empty?

      kept = headers.except(*SKIPPED_HEADERS)
      if word = [ *kept.values, *bodies.map(&:last) ].find(&:expansion)
        return unreadable("This command takes #{word.text[EXPANSION]} from the shell, which postie does not run. Write the value in its place.")
      end
      if file = bodies.filter_map { |kind, word| file_in(kind, word.text) }.first
        return unreadable(file_words(file))
      end

      body = bodies.map { |kind, word| kind == :encoded ? encoded(word.text) : word.text }.join(bodies.first.first == :json ? "" : "&")
      query = (url.text[/\?([^#]*)/, 1] unless url.nil? || url.expansion).to_s
      query, body = [ query.presence, body ].compact.join("&"), "" if get
      default_type = bodies.first.first == :json ? "application/json" : Webhook::Reading::FORM

      webhook request_method: request_method || (get ? "GET" : "POST"), query:, body:,
        headers: { "content-type" => default_type, **kept.transform_values(&:text) }
    end

    # Each option of the command with its value, or nil with a word that is no option. A short option can be among others in
    # one word, as in -sSX POST, and can have its value in the rest of the word, as in -XPOST.
    def options(words)
      words = words.dup
      while (word = words.shift)
        if word.text.match?(/\A--./)
          yield word.text, (value_after(words) if VALUED.include?(word.text))
        elsif word.text.match?(/\A-./)
          word.text.chars.drop(1).each_with_index do |letter, index|
            option, rest = "-#{letter}", word.text[(index + 2)..]
            next yield(option, nil) unless VALUED.include?(option)

            yield option, (rest.empty? ? value_after(words) : Word.new(rest, word.expansion))
            break
          end
        else
          yield nil, word
        end
      end
    end

    def value_after(words)
      words.shift || Word.new("", false)
    end

    # Adds a header as curl does: "Name: value" sets it, "Name;" sends it empty, and "Name:" leaves it out.
    def header(word, headers)
      return false if word.text.start_with?("@")

      name, mark, value = word.text.partition(/[:;]/)
      name, value = name.strip.downcase, value.strip
      if mark == ";" && value.empty?
        headers[name] = Word.new("", false)
      elsif mark == ":"
        value.empty? ? headers.delete(name) : headers[name] = Word.new(value, word.expansion)
      end
      true
    end

    # The file that a body reads, as curl reads it: @file, and for --data-urlencode also name@file, where no = comes first.
    def file_in(kind, text)
      case kind
      when :raw then nil
      when :encoded then text[/\A[^@=]*@(.*)\z/m, 1]
      else text[/\A@(.*)\z/m, 1]
      end
    end

    # --data-urlencode: content, =content, name=content.
    def encoded(text)
      name, content = text.include?("=") ? text.split("=", 2) : [ "", text ]
      [ name.presence, ERB::Util.url_encode(content) ].compact.join("=")
    end

    # A word ends at <, so a file that the shell makes, as in @<(command), has no name here.
    def file_words(file)
      what = case file
      when "-" then "what it reads from the terminal"
      when "" then "a file"
      else "the file #{file}"
      end

      "This command sends #{what}, which postie does not read. Paste what is in it instead."
    end

    # The words of a command as a shell splits them, up to the end of the first command, or nil when a quote has no end.
    def split(command)
      scanner = StringScanner.new(command)
      words = []

      until scanner.skip(/[ \t\r\n]*/) && (scanner.eos? || scanner.check(/[|&;<>]/))
        text, expansion = +"", false
        until scanner.eos? || scanner.check(WORD_END)
          if scanner.scan(/'([^']*)'/)
            text << scanner[1]
          elsif scanner.scan(/\$'((?:[^'\\]|\\.)*)'/m)
            text << ansi_c(scanner[1])
          elsif scanner.scan(/"((?:[^"\\]|\\.)*)"/m)
            expansion ||= scanner[1].gsub(/\\./m, "").match?(EXPANSION)
            text << scanner[1].gsub(/\\([$`"\\\n])/, '\1')
          elsif scanner.scan(/\\(.)/m)
            text << scanner[1]
          elsif scanner.scan(/[^ \t\r\n|&;<>'"\\]+/)
            expansion ||= scanner.matched.match?(EXPANSION)
            text << scanner.matched
          else
            return
          end
        end
        words << Word.new(text, expansion)
      end
      words
    end

    ANSI_C = { "n" => "\n", "t" => "\t", "r" => "\r", "\\" => "\\", "'" => "'", "\"" => "\"", "e" => "\e", "a" => "\a", "b" => "\b", "f" => "\f", "v" => "\v" }.freeze

    # The text of $'...', as bash reads it.
    def ansi_c(text)
      text.gsub(/\\(x\h{1,2}|u\h{1,4}|U\h{1,8}|.)/m) do
        escape = $1
        case escape[0]
        when "x" then [ escape[1..].hex ].pack("C").force_encoding(Encoding::UTF_8)
        when "u", "U" then escape[1..].hex.chr(Encoding::UTF_8)
        else ANSI_C.fetch(escape, "\\#{escape}")
        end
      rescue RangeError
        "\\#{escape}"
      end
    end
end
