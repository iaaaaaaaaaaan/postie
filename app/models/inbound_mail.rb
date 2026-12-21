# A mail, before postie knows whether it becomes an event. A stranger wrote it, so nothing in it can make postie fail, or keep
# postie busy for long. Only who it is for is read here, and the rest in a process of its own: InboundMail::Reading.
class InboundMail
  METHOD = "MAIL" # in place of the method of a request
  MAX_SIZE = Webhook::MAX_BODY_SIZE
  MOST_RECIPIENTS = 20

  # A mail server writes these, for the address that it got the mail for. To and Cc can name a list, or nobody.
  ENVELOPE = %w[ x-original-to envelope-to delivered-to x-forwarded-to ]
  ADDRESSED = %w[ to cc ]

  # What stands for the token of a source, so that an event does not give its address away to whoever reads the message.
  HIDDEN = "hidden"

  TOKEN = /(?<![a-zA-Z0-9])[a-zA-Z0-9]{#{Source::TOKEN_LENGTH}}/
  # What follows it in an address. Many mail servers take one with a tag, as in token+tag@example.com.
  AT = /(?:\+(?>[^\s@]{0,64}))?@/

  class << self
    # Makes an event of a mail in each source that it is for, or refuses it there. One to nobody makes nothing. Everything is in
    # the database when this returns. When it raises, nothing is, and the mail server sends the mail again.
    def receive(raw)
      mail = new(raw)
      recipients = mail.recipients
      mail.reading if recipients.any? # before the transaction, which would stay open for as long as that takes

      ApplicationRecord.transaction do
        recipients.map { |source, old_address| source.receive_mail(mail, old_address:) }
      end
    end

    # A mail as a service sends it to this source. No mail server brought it.
    def sample(source)
      example = source.sender.sample

      mail = Mail.new(to: source.mail_address || "sample@example.com", "User-Agent": Source::Intake::SAMPLED_BY, **example.headers)
      mail.text_part = Mail::Part.new(content_type: "text/plain; charset=UTF-8", body: example.payload[:text])
      mail.html_part = Mail::Part.new(content_type: "text/html; charset=UTF-8", body: example.payload[:html])
      example.payload[:attachments].each { |name, content| mail.attachments[name] = content }

      new(mail.to_s, request_method: nil)
    end
  end

  def initialize(raw, request_method: METHOD)
    @raw, @request_method, @size = raw, request_method, raw.bytesize
    raw = raw.b.lstrip
    # Without a regular expression, which has a second, and on a busy server a long mail takes more.
    ends_at, blank_line = [ "\n\r\n", "\n\n" ].filter_map { |line| [ raw.index(line), line ] if raw.include?(line) }.min
    @head = Head.new(raw[...ends_at])
    @body = ends_at ? raw[(ends_at + blank_line.size)..] : ""
  end

  # Each source that the mail is for, with its old address when the mail came to that.
  def recipients
    (known.slice(*tokens_in(ENVELOPE)).presence || known).values.uniq(&:first)
  end

  # Why postie makes no event of the mail, or nil.
  def fault
    if too_large?
      "The mail is #{ActiveSupport::NumberHelper.number_to_human_size(@size - MAX_SIZE)} over the limit of #{MAX_SIZE / 1.megabyte} MiB."
    elsif own?
      "postie sent this mail itself, and an event of it could go around in a circle."
    elsif answer?
      "It is an automatic answer to another mail, such as an out-of-office note."
    else
      reading.fault
    end
  end

  # The mail as what a webhook has. One that postie does not read, or sent itself, has no body. postie writes the JSON of the
  # body itself, so the brackets in its strings do not count against the limits of JSON from a sender.
  def webhook(old_address: nil)
    body = content

    Webhook.new(request_method: @request_method, old_url_id: old_address&.id, headers: clean(reading.headers), body:, size: @size, checksum:,
      reading: (Webhook::Reading.new("json", body) if body))
  end

  # Of a mail that has no body above, only the headers.
  def reading
    @reading ||= Reading.of(@head, too_large? || own? ? "" : @body)
  end

  private
    def too_large?
      @size > MAX_SIZE
    end

    def own?
      @head.values("x-loop").flat_map { it.split(/[\s,]+/) }.include?(ApplicationMailer.host)
    end

    # RFC 3834 and RFC 3464. An alert is auto-generated, which is no answer.
    def answer?
      @head.values("auto-submitted").grep(/\A\s*auto-replied\b/i).any? ||
        @head.values("content-type").grep(/report-type\s*=\s*"?(delivery-status|disposition-notification)\b/i).any?
    end

    def content
      JSON.generate(clean(reading.content)) unless reading.content.nil? || too_large? || own?
    end

    # What a mail without an id is known by, when the mail server sends it again.
    def checksum
      @checksum ||= OpenSSL::Digest::SHA256.hexdigest(@raw) unless too_large?
    end

    # One secret after another, because one pattern for all takes seconds.
    def clean(value)
      case value
      when String then secrets.reduce(value) { |rest, secret| rest.gsub(secret, HIDDEN) }
      when Array then value.map { clean it }
      when Hash then value.transform_values { clean it }
      else value
      end
    end

    # The tokens that the mail came to, and the one of any other address that a source has, or had until a person stopped it.
    def secrets
      @secrets ||= [ *known.keys.map { /#{it}/i }, token_at(Rails.configuration.x.inbound_mail.domain) ].compact
    end

    # With the two cases of each letter, because a pattern that ignores the case takes seconds for many @.
    def token_at(domain)
      /#{TOKEN}(?=#{AT}#{Regexp.escape(domain).gsub(/[a-z]/i) { "[#{it.downcase}#{it.upcase}]" }})/ if domain
    end

    # The tokens that the mail names, each with its source, and with its old address when it is one.
    def known
      @known ||= tokens_in(ENVELOPE + ADDRESSED).index_with { Source.at(it) }.select { |_, (source, _)| source&.mail? }
    end

    def tokens_in(names)
      @head.values(*names).flat_map { it.scan(/#{TOKEN}(?=#{AT})/) }.map(&:downcase).uniq.first(MOST_RECIPIENTS)
    end
end
