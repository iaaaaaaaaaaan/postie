# A service that sends webhooks. A new one is a class here, a place in ALL, and an entry in
# app/javascript/transform/edges.js, with what the editor of a connection needs.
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
  end

  def key
    self.class.name.demodulize.underscore
  end

  def setup
  end

  def form
  end

  def signature
  end

  def check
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
    one_line webhook.headers[id_header]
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

    def id_header
    end
end
