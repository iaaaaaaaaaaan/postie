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
#   identifies    the id that the sender gave a webhook
#   sample        a webhook as the sender sends it: what to call it, its headers and its payload
class Source::Kind
  Sample = Data.define(:name, :headers, :payload)

  attr_reader :key, :title, :setup, :signature, :check, :secret_name, :secret_hint

  def initialize(key:, title:, sends:, sample:, setup: nil, signature: nil, check: title, secret_name: nil, secret_hint: nil, names: ->(_) { }, identifies: ->(_) { })
    @key, @title, @setup = key, title, setup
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
      setup: "In GitHub, set Content type to application/json.",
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
