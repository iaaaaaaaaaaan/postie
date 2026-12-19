# What an agent can ask, and what postie answers: which events there are, and to send them to a URL. The events themselves
# go to that URL only, and never through here.
class Mcp::Server
  METHODS = {
    "server/discover" => :discover, "events/list" => :list, "events/subscribe" => :subscribe, "events/unsubscribe" => :unsubscribe
  }
  INSTRUCTIONS = "postie sends webhooks on to whoever subscribes to them. Call events/list for its sources, and events/subscribe with webhook delivery. A person approves each subscription in postie before any event goes out. Events that come before that wait."

  SUBSCRIPTION_TIMES = 1.minute.in_milliseconds..30.days.in_milliseconds
  SUBSCRIPTION_TIME = 1.day.in_milliseconds
  CHECKS = 5 # of callback URLs, each minute, by one agent and at one host

  def initialize(agent)
    @agent = agent
  end

  # The result of a request, or an Mcp::Error.
  def answer(request)
    request.check
    method = METHODS[request.method] or raise Mcp::Error.unknown_method(request.method)

    { resultType: "complete", **send(method, request.params) }.deep_merge(_meta: { "io.modelcontextprotocol/serverInfo": { name: "postie", version: Rails.configuration.x.version } })
  end

  private
    def discover(_)
      { supportedVersions: [ Mcp::VERSION ], capabilities: { extensions: { Mcp::EVENTS => {} } }, instructions: INSTRUCTIONS, ttlMs: 1.hour.in_milliseconds, cacheScope: "private" }
    end

    def list(_)
      sources = Source.order(:name, :id)

      { events: sources.any? ? [ event_of(sources) ] : [] }
    end

    def event_of(sources)
      {
        name: Subscription::EVENT, title: "Webhook received", delivery: [ "webhook" ],
        description: "A webhook that one source of postie received. A person approves the subscription in postie first. Events wait for that, and wait past the most that the person lets through in an hour.",
        inputSchema: {
          type: "object", required: [ "source" ], additionalProperties: false,
          properties: { source: { type: "string", description: "The id of the source.", oneOf: sources.map { { const: it.id.to_s, title: it.name } } } }
        },
        payloadSchema: { type: "object", description: "The webhook, as a person set it up in postie. Without a change it is the body as the source received it." }
      }
    end

    def subscribe(params)
      check_name params
      source, url, secret = source_in(params), *delivery_in(params).values_at("url", "secret")
      ends_at = end_in(params)
      subscription = @agent.subscription_to(source, url)
      raise Mcp::Error.forbidden if subscription.refused?

      subscription.secret = secret
      raise Mcp::Error.invalid("delivery.#{subscription.errors.first.attribute} #{subscription.errors.first.message}.") if subscription.invalid?

      check_room if subscription.new_record? || subscription.ended?
      verify subscription unless @agent.verified?(url)
      describe @agent.subscribe(source, url:, secret:, ends_at:)
    end

    def unsubscribe(params)
      check_name params
      subscription = @agent.subscription_to(source_in(params), delivery_in(params, mode: false)["url"])
      raise Mcp::Error.not_found("subscription") if subscription.new_record? || subscription.closed?

      subscription.unsubscribe
      {}
    end

    def check_name(params)
      raise Mcp::Error.invalid("name must be a text.") unless params["name"].is_a?(String)
      raise Mcp::Error.not_found("event") unless params["name"] == Subscription::EVENT
    end

    def source_in(params)
      arguments = params["arguments"]
      id = arguments["source"] if arguments.is_a?(Hash) && arguments.keys == [ "source" ]

      (Source.find_by(id:) if id.is_a?(String) && id.match?(/\A[1-9]\d{0,17}\z/)) ||
        raise(Mcp::Error.invalid("arguments must be an object with source, the id of one of the sources in events/list."))
    end

    def delivery_in(params, mode: true)
      delivery = params["delivery"]
      raise Mcp::Error.invalid("delivery must be an object.") unless delivery.is_a?(Hash)
      raise Mcp::Error.unsupported("deliveryMode", delivery["mode"]) if mode && delivery["mode"] != "webhook"
      raise Mcp::Error.invalid("delivery.url must be a text.") unless delivery["url"].is_a?(String)

      delivery
    end

    # The agent says for how long, or with null that it never ends. Without a word from it, postie decides.
    def end_in(params)
      time = params.fetch("ttlMs", SUBSCRIPTION_TIME)
      raise Mcp::Error.invalid("ttlMs must be a whole number, or null for no end.") unless time.nil? || time.is_a?(Integer)

      (time.clamp(SUBSCRIPTION_TIMES) / 1000.0).seconds.from_now if time
    end

    def check_room
      max = Destination::Agent::MAX_SUBSCRIPTIONS
      raise Mcp::Error.exhausted("subscriptions", max) if @agent.subscriptions.where.not(id: Subscription.closed).count >= max
    end

    def verify(subscription)
      [ "agent #{@agent.id}", "host #{URI(subscription.url).hostname}" ].each do |who|
        raise Mcp::Error.exhausted("verifications", CHECKS) if Rails.cache.increment("mcp/checks of #{who}", 1, expires_in: 1.minute).to_i > CHECKS
      end

      reason = @agent.verify(subscription)
      raise Mcp::Error.callback(reason) if reason
    rescue PublicAddress::Missing => error
      raise Mcp::Error.invalid("delivery.url: #{error.message}")
    end

    # The protocol has no word for an approval. What it has is "throttled": delayed, and not failing.
    def describe(subscription)
      status = subscription.delivery_status

      {
        id: subscription.uid, refreshBefore: subscription.ends_at&.utc&.iso8601, cursor: nil, truncated: false,
        deliveryStatus: {
          active: true, lastDeliveryAt: status[:last_delivery_at]&.utc&.iso8601, lastError: status[:last_error],
          throttled: status[:held], retryAfterMs: status[:held_for]&.in_milliseconds
        }.compact.reverse_merge(lastError: nil),
        _meta: { "postie/approval": subscription.decision }
      }
    end
end
