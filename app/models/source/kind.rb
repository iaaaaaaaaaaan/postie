# What sends to a source. Each kind is one entry of ALL, and no other code names a kind.
#
#   key, title    its id in the database, and its name
#   setup         where the sender takes the URL, or nil
#   form          what the sender calls the URL and the secret, when it asks for both at once, and which events to select
#   signature     how the sender signs a webhook, or nil when it does not
#   check         the name of that check, where it is not the title
#   secret_hint   where the sender takes the secret that postie made, and `guide` the page that says more, or nil
#   sends         whether a webhook looks like one of this kind
#   names         what to call a webhook, in one or two parts
#   topic         which webhooks look alike, when their names tell more than that
#   tells         what happened, in a sentence for a chat, and the page about it, when the sender says more than its names
#   identifies    the id that the sender gave a webhook, and gives it again when it repeats the webhook
#   handshake     how the sender checks the URL before it sends webhooks, or nil when it does not
#   sample        a webhook as the sender sends it: what to call it, its headers and its payload
class Source::Kind
  Sample = Data.define(:name, :headers, :payload) do
    def body = JSON.generate(payload)
  end

  # A header that says what happened, such as x-event-key, and ce-type of CloudEvents.
  NAMES_EVENT = /(?:\A|-)(?:event|topic)(?:-(?:key|type|name))?\z|\Ace-type\z/

  # The fields in which most services say what happened, or to whom, the first of them the best. A key such as fullName is a
  # name too.
  TOLD_IN = [ /\Atitle\z/i, /\Asubject\z/i, /\Amessage\z/i, /\Atext\z/i, /name\z/i ]
  READ = 10_000 # characters of a text, and no more, since a sender waits for the answer to its webhook
  PAGE = %r{\Ahttps?://[^\s\0]{1,2000}\z}

  # `choice` is the one after which a person can select the events.
  Form = Data.define(:url, :secret, :choice, :events)

  attr_reader :key, :title, :setup, :form, :signature, :check, :secret_hint, :guide, :handshake

  def initialize(
    key:, title:, sends:, sample:, setup: nil, form: nil, signature: nil, check: title, secret_hint: nil, guide: nil,
    names: ->(_) { }, topic: names, tells: ->(_) { }, identifies: ->(_) { }, handshake: nil
  )
    @key, @title, @setup, @form, @handshake = key, title, setup, form, handshake
    @signature, @check, @secret_hint, @guide = signature, check, secret_hint, guide
    @sends, @names, @topic, @tells, @identifies, @sample = sends, names, topic, tells, identifies, sample
  end

  def sends?(webhook)
    @sends.call(webhook)
  end

  def event_name(webhook) = words_of(@names, webhook)
  def topic(webhook) = words_of(@topic, webhook)

  # What an event says happened, and the page about it, where it says so. A chat has more readers than the wire, so a field that
  # postie does not know, such as a token, never gets there.
  def tells(webhook)
    what, link = @tells.call(webhook)

    { what: label(what.presence || event_name(webhook), most: 500), link: (link if link&.match?(PAGE)) }
  end

  def sender_id(webhook)
    label @identifies.call(webhook)
  end

  def sample
    Sample.new(**@sample.call)
  end

  ALL = [
    # https://docs.github.com/en/webhooks/webhook-events-and-payloads#delivery-headers
    # https://docs.github.com/en/webhooks/using-webhooks/creating-webhooks#creating-a-repository-webhook
    new(
      key: "github",
      title: "GitHub",
      setup: "In a repository on GitHub, open Settings, then Webhooks, and click Add webhook.",
      form: Form.new(
        url: "Payload URL", secret: "Secret", choice: "Let me select individual events",
        events: [ "Issue comments", "Issues", "Pull request reviews", "Pull requests", "Pushes", "Releases", "Workflow runs" ]
      ),
      signature: Source::GithubSignature,
      secret_hint: "In GitHub, paste it as the Secret of the webhook.",
      sends: ->(webhook) { webhook.headers.key?("x-github-event") },
      names: ->(webhook) { Source::GithubEvent.new(webhook).kind },
      tells: ->(webhook) { Source::GithubEvent.new(webhook).then { [ it.sentence, it.page ] } },
      identifies: ->(webhook) { webhook.headers["x-github-delivery"] },
      sample: -> {
        commit = { id: SecureRandom.hex(20), message: "Retry failed deliveries with backoff", url: "https://github.com/octocat/hello-world/commits", author: { name: "octocat" } }
        {
          name: "A GitHub push",
          headers: { "x-github-event" => "push", "x-github-delivery" => SecureRandom.uuid },
          payload: {
            ref: "refs/heads/main",
            repository: { full_name: "octocat/hello-world", html_url: "https://github.com/octocat/hello-world" },
            pusher: { name: "octocat" },
            sender: { login: "octocat" },
            compare: "https://github.com/octocat/hello-world/compare",
            commits: [ commit ],
            head_commit: commit
          }
        }
      }
    ),
    # https://docs.aws.amazon.com/sns/latest/dg/sns-message-and-json-formats.html
    new(
      key: "sns",
      title: "Amazon SNS",
      setup: "In Amazon SNS, add a subscription to the topic, with the protocol HTTPS and this URL as the endpoint.",
      sends: ->(webhook) { webhook.headers.key?("x-amz-sns-message-type") },
      names: ->(webhook) { webhook.fields["Subject"] || webhook.headers["x-amz-sns-message-type"] },
      topic: ->(webhook) { webhook.headers["x-amz-sns-message-type"] },
      # CloudWatch sends an alarm as JSON in the message. With raw delivery, the message is all that comes.
      tells: ->(webhook) {
        subject, message = webhook.fields.values_at("Subject", "Message")
        inner = message.is_a?(String) ? Webhook.new(headers: { "content-type" => "text/plain" }, body: message) : webhook
        alarm, reason = inner.fields.values_at("AlarmName", "NewStateReason")

        [ subject || alarm, reason || GENERIC.tells(inner)[:what] ].filter_map { first_line(it) }.join(": ")
      },
      identifies: ->(webhook) { webhook.headers["x-amz-sns-message-id"] },
      handshake: Source::Handshake.new(
        says: "Amazon SNS sends a confirmation to this URL, and nothing else until postie has confirmed the subscription at AWS. postie does that by itself.",
        asks: ->(webhook) { webhook.request_method == "POST" && webhook.headers["x-amz-sns-message-type"].in?(%w[ SubscriptionConfirmation UnsubscribeConfirmation ]) },
        answers: ->(webhook) {
          confirm_url, topic = Source::SnsSubscription.of(*webhook.fields.values_at("TopicArn", "Token"))

          # Its token would start the subscription again.
          if webhook.headers["x-amz-sns-message-type"] == "UnsubscribeConfirmation"
            { note: "It says that the subscription#{" to #{topic}" if topic} ended, so nothing more comes from it." }
          elsif confirm_url
            { note: "It asked postie to confirm a subscription to #{topic} at AWS.", confirm_url: }
          else
            { status: 400, note: "The confirmation names no topic of Amazon SNS with a token, so postie did not visit AWS." }
          end
        }
      ),
      sample: -> {
        id, topic = SecureRandom.uuid, "arn:aws:sns:us-west-2:123456789012:deploys"
        {
          name: "An Amazon SNS message",
          headers: {
            "content-type" => "text/plain; charset=UTF-8",
            "x-amz-sns-message-type" => "Notification", "x-amz-sns-message-id" => id, "x-amz-sns-topic-arn" => topic
          },
          payload: {
            Type: "Notification", MessageId: id, TopicArn: topic, Subject: "Deploy finished",
            Message: "api 1.2.0 is live in us-west-2.", Timestamp: Time.current.utc.iso8601(3)
          }
        }
      }
    ),
    new(
      key: "generic",
      title: "Generic webhook",
      signature: StandardWebhooks,
      check: "Standard Webhooks",
      secret_hint: "Give it to the sender. It signs webhook-id, webhook-timestamp and the body of each webhook, and sends the signature as webhook-signature.",
      guide: "https://www.standardwebhooks.com",
      sends: ->(_) { true },
      topic: ->(webhook) {
        header = webhook.headers.find { |name, _| NAMES_EVENT.match?(name) }&.last
        [ header || webhook.fields.values_at(*%w[ type event event_type eventType event_name webhookEvent object_kind kind topic ]).find { it.is_a?(String) }, webhook.fields["action"] ]
      },
      # As in "order.paid: Order 1042".
      tells: ->(webhook) {
        payload = webhook.reading.payload if webhook.reading.is_a?(Webhook::Reading)
        [ GENERIC.topic(webhook), told_in(payload) ].compact.uniq(&:downcase).join(": ")
      },
      identifies: ->(webhook) { webhook.headers["webhook-id"] },
      sample: -> {
        now = Time.current.utc
        {
          name: "A paid order",
          headers: { "webhook-id" => StandardWebhooks.new_id, "webhook-timestamp" => now.to_i.to_s },
          payload: { type: "order.paid", timestamp: now.iso8601(3), data: { id: "ord_1042", name: "Order 1042", total: "48.00", currency: "EUR" } }
        }
      }
    )
  ].freeze

  GENERIC = ALL.last

  def self.find(key)
    ALL.find { |kind| kind.key == key }
  end

  # The first kind that a webhook looks like.
  def self.of(webhook)
    ALL.find { |kind| kind.sends?(webhook) }
  end

  # The first kind whose check of the URL a request looks like.
  def self.checking(webhook)
    ALL.find { |kind| kind.handshake&.asks?(webhook) }
  end

  # The first line of a text that says something.
  def self.first_line(text)
    text.first(READ)[/\S[^\r\n]*/]&.rstrip if text.is_a?(String)
  end

  # What a payload says in words. In the form of https://github.com/standard-webhooks/standard-webhooks the event is in its data,
  # and what else it says is beside that.
  def self.told_in(payload)
    return first_line(payload) unless payload.is_a?(Hash)

    fields = [ payload["data"], payload ].grep(Hash).flat_map { it.first(1_000) }.select { |_, value| first_line(value) }
    TOLD_IN.each { |key| fields.each { |name, value| return first_line(value) if name.match?(key) } }
    nil
  end

  def self.signing
    ALL.select(&:signature)
  end

  private
    def words_of(parts, webhook)
      label Array(parts.call(webhook)).grep(String).compact_blank.join(" · ")
    end

    # PostgreSQL stores no null character, and one that turns the direction of a text turns what stands after it too. The limit comes before squish, which takes 100 bytes for each space of a run.
    def label(value, most: 255)
      value.first(READ).delete("\0\u202a-\u202e\u2066-\u2069").squish.truncate(most).presence if value.is_a?(String)
    end
end
