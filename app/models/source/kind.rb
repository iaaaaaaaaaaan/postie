class Source::Kind
  include Webhook::Excerpt

  GENERIC = Generic.new
  ALL = [ Github.new, Sns.new, GENERIC ].freeze

  WEB_PAGE = %r{\Ahttps?://[^\s\0]{1,2000}\z}

  Form = Data.define(:url, :secret, :choice, :events)

  Sample = Data.define(:name, :headers, :payload) do
    def body
      JSON.generate(payload)
    end
  end

  class << self
    def find(key)
      ALL.find { |kind| kind.key == key }
    end

    def of(webhook)
      ALL.find { |kind| kind.sends?(webhook) }
    end

    def checking(webhook)
      ALL.find { |kind| kind.checks_url?(webhook) }
    end

    def signing
      ALL.select(&:signature)
    end

    def services
      ALL.excluding(GENERIC)
    end
  end

  def key
    self.class.name.demodulize.underscore
  end

  def setup
  end

  def form
  end

  # What checks a webhook with a secret that the sender and postie share.
  def signature
  end

  def signs_with_certificate?
    false
  end

  def signature_title
    title
  end

  def secret_hint
  end

  def guide
  end

  def url_check_hint
  end

  def checks_url?(webhook)
    false
  end

  def event_name(webhook)
    one_line in_words(names(webhook))
  end

  def topic(webhook)
    one_line in_words(topics(webhook))
  end

  def tells(webhook)
    { what: what(webhook), link: link(webhook) }
  end

  def sender_id(webhook)
    one_line webhook.headers[delivery_id_header]
  end

  # The body in JSON for a transform, with the JSON open that its sender put into a text.
  def opened(body)
    body
  end

  # The part of the body that says what happened.
  def news_in(body)
    body
  end

  private
    def in_words(parts)
      parts.grep(String).compact_blank.join(" · ")
    end

    def names(webhook)
      []
    end

    def topics(webhook)
      names(webhook)
    end

    def what(webhook)
      one_line sentence(webhook).presence || event_name(webhook), most: 500
    end

    def sentence(webhook)
    end

    def link(webhook)
      url = page(webhook)
      url if url&.match?(WEB_PAGE)
    end

    def page(webhook)
    end

    def delivery_id_header
    end
end
