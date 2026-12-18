# What sends to a source. Each kind is one entry of ALL, and no other code names a kind.
#
#   key, title    its id in the database, and its name
#   setup         what to set at the sender besides the URL, or nil
#   signature     how the sender signs a webhook, or nil when it does not
#   check         the name of that check, where it is not the title
#   secret_name   what the sender calls the secret that it makes, or nil when postie makes the secret
#   secret_hint   where the sender shows its secret, or takes the one of postie
#   sends         whether a webhook looks like one of this kind
#   names         what to call a webhook, in one or two parts
#   identifies    the id that the sender gave a webhook, and gives it again when it repeats the webhook
#   receipt       what the sender gets for a webhook that became an event
#   sample        a webhook as the sender sends it: what to call it, its headers and its payload
class Source::Kind
  Receipt = Data.define(:status, :content_type, :body)

  Sample = Data.define(:name, :headers, :payload) do
    def body
      headers["content-type"] == Webhook::Reading::FORM ? URI.encode_www_form(payload) : JSON.generate(payload)
    end
  end

  ACCEPTED = Receipt.new(status: 202, content_type: "text/plain", body: "Accepted.\n")
  # For a sender that takes only a 200 for a success, and sends the webhook again after a 202.
  OK = ACCEPTED.with(status: 200)

  attr_reader :key, :title, :setup, :signature, :check, :secret_name, :secret_hint, :receipt

  def initialize(
    key:, title:, sends:, sample:, setup: nil, signature: nil, check: title, secret_name: nil, secret_hint: nil,
    names: ->(_) { }, identifies: ->(_) { }, receipt: ACCEPTED
  )
    @key, @title, @setup, @receipt = key, title, setup, receipt
    @signature, @check, @secret_name, @secret_hint = signature, check, secret_name, secret_hint
    @sends, @names, @identifies, @sample = sends, names, identifies, sample
  end

  def makes_secret?
    secret_name.present?
  end

  def sends?(webhook)
    @sends.call(webhook)
  end

  def event_name(webhook)
    label Array(@names.call(webhook)).grep(String).compact_blank.join(" · ")
  end

  def sender_id(webhook)
    label @identifies.call(webhook)
  end

  def sample
    Sample.new(**@sample.call)
  end

  ALL = [
    # https://docs.github.com/en/webhooks/webhook-events-and-payloads#delivery-headers
    # https://docs.github.com/en/webhooks/using-webhooks/validating-webhook-deliveries
    new(
      key: "github",
      title: "GitHub",
      signature: Source::Signature.new(header: "x-hub-signature-256", prefix: "sha256="),
      secret_hint: "In GitHub, paste it as the Secret of the webhook.",
      sends: ->(webhook) { webhook.headers.key?("x-github-event") },
      names: ->(webhook) { [ webhook.headers["x-github-event"], webhook.fields["action"] ] },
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
    # https://docs.stripe.com/webhooks#verify-events
    # https://docs.stripe.com/api/events/object
    new(
      key: "stripe",
      title: "Stripe",
      signature: Source::TimedSignature.new(header: "stripe-signature", tolerance: 5.minutes),
      secret_name: "the endpoint's signing secret",
      secret_hint: "In Stripe, open Webhooks in Workbench, select the endpoint, and click Reveal secret. It starts with whsec_.",
      sends: ->(webhook) { webhook.fields["object"].in?(%w[ event v2.core.event ]) },
      names: ->(webhook) { webhook.fields["type"] },
      identifies: ->(webhook) { webhook.fields["id"] },
      sample: -> {
        {
          name: "A Stripe payment",
          headers: {},
          payload: {
            id: "evt_#{SecureRandom.alphanumeric(24)}",
            object: "event",
            type: "payment_intent.succeeded",
            created: Time.current.to_i,
            livemode: false,
            data: { object: { id: "pi_#{SecureRandom.alphanumeric(24)}", object: "payment_intent", amount: 12000, currency: "usd", status: "succeeded" } }
          }
        }
      }
    ),
    # https://shopify.dev/docs/apps/build/webhooks/delivery-structure
    # https://shopify.dev/docs/apps/build/webhooks/verify-deliveries
    new(
      key: "shopify",
      title: "Shopify",
      signature: Source::Signature.new(header: "x-shopify-hmac-sha256", encoding: :base64digest),
      secret_name: "your Shopify app's client secret",
      secret_hint: "In the Dev Dashboard of Shopify, open the app, and then Settings. The secret is under Credentials.",
      sends: ->(webhook) { webhook.headers.key?("x-shopify-topic") },
      names: ->(webhook) { [ webhook.headers["x-shopify-topic"], webhook.fields["name"] ] },
      # Not x-shopify-event-id, which the webhooks of several subscriptions share.
      identifies: ->(webhook) { webhook.headers["x-shopify-webhook-id"] },
      sample: -> {
        number = rand(1001..9999)
        {
          name: "A Shopify order",
          headers: {
            "x-shopify-topic" => "orders/create",
            "x-shopify-shop-domain" => "example.myshopify.com",
            "x-shopify-api-version" => "2026-10",
            "x-shopify-webhook-id" => SecureRandom.uuid,
            "x-shopify-event-id" => SecureRandom.uuid,
            "x-shopify-triggered-at" => Time.current.utc.iso8601(9)
          },
          payload: {
            id: 5_741_203_000_000 + number,
            name: "##{number}",
            order_number: number,
            currency: "USD",
            total_price: "96.00",
            financial_status: "paid",
            line_items: [ { title: "Canvas tote", quantity: 3, price: "32.00" } ],
            customer: { first_name: "Chloe" }
          }
        }
      }
    ),
    # https://developer.atlassian.com/cloud/trello/guides/rest-api/webhooks/
    new(
      key: "trello",
      title: "Trello",
      setup: "Trello makes a webhook through its API. Give it this URL as the callbackURL.",
      signature: Source::Signature.new(header: "x-trello-webhook", digest: "SHA1", encoding: :base64digest, covers_url: true),
      secret_name: "your Trello app's secret",
      secret_hint: "Open the app at trello.com/apps/admin. The Trello Auth tab has the secret.",
      sends: ->(webhook) { webhook.dig("action", "type").is_a?(String) && webhook.fields["model"].is_a?(Hash) },
      names: ->(webhook) { [ webhook.dig("action", "type"), webhook.dig("action", "data", "card", "name") ] },
      identifies: ->(webhook) { webhook.dig("action", "id") },
      receipt: OK,
      sample: -> {
        board = { id: SecureRandom.hex(12), name: "Platform" }
        {
          name: "A Trello card",
          headers: {},
          payload: {
            action: {
              id: SecureRandom.hex(12), type: "createCard", date: Time.current.utc.iso8601(3),
              data: { card: { id: SecureRandom.hex(12), name: "Rotate the staging certificates", idShort: 214 }, list: { name: "To do" }, board: },
              memberCreator: { id: SecureRandom.hex(12), fullName: "Ana Torres", username: "ana" }
            },
            model: board
          }
        }
      }
    ),
    # https://docs.dropboxapi.com/dropbox-api/docs/webhooks
    new(
      key: "dropbox",
      title: "Dropbox",
      setup: "In the App Console of Dropbox, open the app and add this URL under Webhooks.",
      signature: Source::Signature.new(header: "x-dropbox-signature"),
      secret_name: "your Dropbox app's secret",
      secret_hint: "The App Console of Dropbox shows it as App secret, in the settings of the app.",
      sends: ->(webhook) { webhook.dig("list_folder", "accounts").is_a?(Array) },
      names: ->(webhook) { webhook.dig("list_folder", "accounts").size.then { |size| "files changed for #{size} #{size == 1 ? "account" : "accounts"}" } },
      receipt: OK,
      sample: -> {
        {
          name: "A Dropbox change",
          headers: {},
          payload: { list_folder: { accounts: [ "dbid:#{SecureRandom.alphanumeric(35)}" ] }, delta: { users: [ 12_345_678 ] } }
        }
      }
    ),
    # https://developers.facebook.com/docs/graph-api/webhooks/getting-started
    new(
      key: "meta",
      title: "Meta",
      setup: "In the App Dashboard of Meta, open Webhooks and paste this URL as the Callback URL.",
      signature: Source::Signature.new(header: "x-hub-signature-256", prefix: "sha256="),
      secret_name: "your Meta app's App Secret",
      secret_hint: "The App Dashboard of Meta shows it under App settings, Basic.",
      sends: ->(webhook) { webhook.fields["object"].is_a?(String) && webhook.fields["entry"].is_a?(Array) },
      names: ->(webhook) { [ webhook.fields["object"], webhook.dig("entry", 0, "changes", 0, "field") ] },
      receipt: OK,
      sample: -> {
        comment = { item: "comment", verb: "add", message: "Is the store open on Sunday?", from: { id: "5810201", name: "Ben Okafor" } }
        {
          name: "A comment on a Meta page",
          headers: {},
          payload: { object: "page", entry: [ { id: "104553728902115", time: Time.current.to_i, changes: [ { field: "feed", value: comment } ] } ] }
        }
      }
    ),
    # https://developers.asana.com/docs/webhooks-guide
    new(
      key: "asana",
      title: "Asana",
      setup: "Asana makes a webhook through its API. Give it this URL as the target. Use one source for each webhook, because each one has its own secret.",
      signature: Source::Signature.new(header: "x-hook-signature"),
      secret_name: "the secret that Asana sends when it makes the webhook",
      sends: ->(webhook) { webhook.dig("events", 0, "action").is_a?(String) && webhook.dig("events", 0, "resource").is_a?(Hash) },
      names: ->(webhook) { [ webhook.dig("events", 0, "resource", "resource_type"), webhook.dig("events", 0, "action") ] },
      receipt: OK,
      sample: -> {
        event = {
          user: { gid: "1201", resource_type: "user" }, created_at: Time.current.utc.iso8601(3), action: "changed",
          resource: { gid: "1204", resource_type: "task", resource_subtype: "default_task" }, parent: nil, change: { field: "assignee", action: "changed" }
        }
        { name: "An Asana task", headers: {}, payload: { events: [ event ] } }
      }
    ),
    # https://docs.aws.amazon.com/sns/latest/dg/sns-message-and-json-formats.html
    new(
      key: "sns",
      title: "Amazon SNS",
      setup: "In Amazon SNS, add a subscription to the topic, with the protocol HTTPS and this URL as the endpoint.",
      sends: ->(webhook) { webhook.headers.key?("x-amz-sns-message-type") },
      names: ->(webhook) { webhook.fields["Subject"] || webhook.headers["x-amz-sns-message-type"] },
      identifies: ->(webhook) { webhook.headers["x-amz-sns-message-id"] },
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
    # https://www.twilio.com/docs/messaging/guides/webhook-request
    # https://www.twilio.com/docs/usage/security#validating-requests
    new(
      key: "twilio",
      title: "Twilio",
      setup: "In the Twilio Console, set this URL as the webhook of a phone number for incoming messages, with HTTP POST.",
      signature: Source::FormSignature.new(header: "x-twilio-signature", digest: "SHA1", encoding: :base64digest),
      secret_name: "your Twilio account's Auth Token",
      secret_hint: "The Twilio Console shows it under Account Info.",
      sends: ->(webhook) { webhook.fields["AccountSid"].is_a?(String) && webhook.fields.values_at("MessageSid", "CallSid").any?(String) },
      names: ->(webhook) {
        sid, from, status = webhook.fields.values_at("MessageSid", "From", "MessageStatus")
        [ ("#{sid ? "SMS" : "Call"} from #{from}" if from.is_a?(String)), status ]
      },
      # Every status that a message reaches is a webhook with the same MessageSid.
      identifies: ->(webhook) { webhook.fields.values_at("MessageSid", "MessageStatus").compact.join(" ") if webhook.fields["MessageSid"] },
      # Twilio sends any other text to the person who wrote, as a message: https://www.twilio.com/docs/messaging/twiml
      receipt: Receipt.new(status: 200, content_type: "text/xml", body: "<Response/>"),
      sample: -> {
        sid = "SM#{SecureRandom.hex}"
        {
          name: "An SMS to Twilio",
          headers: { "content-type" => Webhook::Reading::FORM },
          payload: {
            MessageSid: sid, SmsSid: sid, SmsMessageSid: sid, AccountSid: "AC#{SecureRandom.hex}", SmsStatus: "received",
            From: "+14155550100", To: "+14155550199", Body: "Is my order on its way?", NumMedia: "0", NumSegments: "1"
          }
        }
      }
    ),
    new(
      key: "uptime",
      title: "Uptime check",
      sends: ->(webhook) { webhook.fields["monitor"].is_a?(String) && webhook.fields["status"].in?(%w[ down up ]) },
      names: ->(webhook) { webhook.fields.values_at("monitor", "status") },
      sample: -> {
        { name: "A monitor that is down", headers: {}, payload: { monitor: "api.example.com", status: "down", checked_at: Time.current.utc.iso8601, response_ms: nil } }
      }
    ),
    new(
      key: "generic",
      title: "Generic webhook",
      signature: Source::Signature.new(header: "x-signature"),
      check: "Shared secret",
      secret_hint: "Give it to the sender. The sender puts the HMAC-SHA256 of the body, made with this secret, in x-signature as hexadecimal digits.",
      sends: ->(_) { true },
      sample: -> {
        { name: "Any JSON", headers: {}, payload: { app: "hello-world", stage: "production", version: "1.2.0", by: "octocat" } }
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

  def self.signing
    ALL.select(&:signature)
  end

  private
    # PostgreSQL stores no null character.
    def label(value)
      value.delete("\0").squish.truncate(255).presence if value.is_a?(String)
    end
end
