# A mail, before postie knows whether it becomes an event. A stranger wrote it, so nothing in it can make postie fail, or keep
# postie busy for long. Its event has its headers, and its Content as JSON.
class InboundMail
  METHOD = "MAIL" # in place of the method of a request
  MAX_SIZE = Webhook::MAX_BODY_SIZE
  LONGEST_HEAD = 64.kilobytes # that postie reads. A longer one only takes time.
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

      ApplicationRecord.transaction do
        mail.recipients.map { |source, old_address| source.receive_mail(mail, old_address:) }
      end
    end

    # A mail as a service sends it to this source. No mail server brought it.
    def sample(source)
      example = source.sender.sample

      mail = Mail.new(to: source.mail_address || "sample@example.com", **example.headers)
      mail.text_part = Mail::Part.new(content_type: "text/plain; charset=UTF-8", body: example.payload[:text])
      mail.html_part = Mail::Part.new(content_type: "text/html; charset=UTF-8", body: example.payload[:html])
      example.payload[:attachments].each { |name, content| mail.attachments[name] = content }

      new(mail.to_s, request_method: nil)
    end
  end

  def initialize(raw, request_method: METHOD)
    @raw, @request_method, @size = raw, request_method, raw.bytesize
    head, @rest = raw.b.lstrip.split(/\r?\n\r?\n/, 2)
    @head = head.to_s.byteslice(0, LONGEST_HEAD)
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
      content.fault
    end
  end

  # The mail as what a webhook has. One that postie does not read, or sent itself, has no body.
  def webhook(old_address: nil)
    Webhook.new(request_method: @request_method, old_url_id: old_address&.id, headers:, body: (content.json unless too_large? || own?), size: @size, checksum:)
  end

  private
    def too_large?
      @size > MAX_SIZE
    end

    def own?
      headers["x-loop"].to_s.split(", ").include?(ApplicationMailer.host)
    end

    # RFC 3834 and RFC 3464. An alert is auto-generated, which is no answer.
    def answer?
      headers["auto-submitted"].to_s.match?(/\A\s*auto-replied\b/i) ||
        headers["content-type"].to_s.match?(/report-type\s*=\s*"?(delivery-status|disposition-notification)\b/i)
    end

    # Without the gem, which takes seconds for many addresses. A name can come more than once.
    def headers
      @headers ||= lines.group_by { |name, _| name.downcase }.transform_values do |fields|
        fields.map { |_, value| clean Text.header(value.strip) }.join(", ")
      end
    end

    # What a mail without an id is known by, when the mail server sends it again.
    def checksum
      @checksum ||= OpenSSL::Digest::SHA256.hexdigest(@raw) unless too_large?
    end

    def content
      @content ||= Content.new(@head, @rest.to_s, clean: method(:clean))
    end

    # One secret after another, because one pattern for all takes seconds.
    def clean(text)
      secrets.reduce(text.delete("\0")) { |rest, secret| rest.gsub(secret, HIDDEN) }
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
      values = lines.filter_map { |name, value| value if names.include?(name.downcase) }
      values.flat_map { it.scan(/#{TOKEN}(?=#{AT})/) }.map(&:downcase).uniq.first(MOST_RECIPIENTS)
    end

    # The name and the value of each header.
    def lines
      @lines ||= @head.gsub(/\r?\n[ \t]+/, " ").scan(/^([!-9;-~]+)[ \t]*:(.*)$/)
    end
end
