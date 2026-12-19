# Takes out of a URL or a mail address whatever can be a key: some services put one in the host, in the path, in the
# query or before the @, and let in whoever has it. A part goes as a whole, because a key can have words and dashes in
# it. A name that looks like a key goes too, which costs no more than the undo of a change.
module Change::Address
  MASK = "••••"

  # Such as orders, v2, OrderCreated, CSV or the 123456789012 of an account. Keys are longer, or mix letters and digits.
  NAME = /\A(?:[A-Z]?[a-z]{1,14}(?:[A-Z][a-z]{2,14}){0,2}\d{0,4}|[A-Z]{1,8}|\d{1,12})\z/
  LONGEST_NAME = 20

  LABEL = /[^.:]+/
  SEGMENT = %r{[^/]+}

  class << self
    def without_keys(address)
      return mailbox(address) unless address.include?("://")

      base, _, query = address.partition("#").first.partition("?")
      scheme, _, rest = base.partition("://")
      host, slash, path = rest.partition("/")

      [ scheme, "://", place(host), slash, names_in(path, SEGMENT), ("?#{without_values(query)}" if query.present?) ].join
    end

    private
      def names_in(text, part)
        text.gsub(part) { name?(it) ? it : MASK }
      end

      def name?(part)
        part.scan(/[^\W_]+|%/).all? { it.length <= LONGEST_NAME && it.match?(NAME) }
      end

      def mailbox(address)
        local, at, host = address.rpartition("@")
        "#{names_in(local, SEGMENT)}#{at}#{names_in(host, LABEL)}"
      end

      def place(authority)
        _sign_in, at, host = authority.rpartition("@")
        "#{MASK unless at.empty?}#{at}#{names_in(host, LABEL)}"
      end

      def without_values(query)
        query.split("&").map { |part| part.include?("=") ? "#{names_in(part.partition("=").first, SEGMENT)}=#{MASK}" : MASK }.join("&")
      end
  end
end
