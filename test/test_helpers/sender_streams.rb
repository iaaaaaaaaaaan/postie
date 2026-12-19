# Webhooks as GitHub, Stripe and Shopify send them, with what varies between two of the same topic: a null or an empty list
# where there is nothing to tell, and a key that is left out. Each gives the headers and the payload of one webhook.
module SenderStreams
  USERS = %w[ octocat hubot monalisa renée-müller ]

  # https://docs.github.com/en/webhooks/webhook-events-and-payloads
  def github(random, organization: true)
    user = ->(login = USERS.sample(random:)) { { login:, id: login.sum, html_url: "https://github.com/#{login}", type: "User", site_admin: false } }
    event, action = [ [ "push" ], [ "push" ], %w[ pull_request opened ], %w[ pull_request closed ], %w[ pull_request review_requested ], %w[ issue_comment created ], %w[ star created ] ].sample(random:)
    commit = -> { { id: random.hex(20), message: "Fix the parser", author: { name: "Octo Cat", email: "octo@example.com", username: ("octocat" if random.rand < 0.7) }.compact, added: [], modified: [ "app.rb" ] } }

    payload =
      case event
      when "push"
        deleted = random.rand < 0.1
        commits = deleted ? [] : Array.new(random.rand(1..4)) { commit.call }
        { ref: "refs/heads/main", before: random.hex(20), created: false, deleted:, base_ref: nil, pusher: { name: "octocat", email: "octo@example.com" }, commits:, head_commit: commits.last }
      when "pull_request"
        merged = action == "closed" && random.rand < 0.8
        reviewer = { requested_reviewer: user.call } if random.rand < 0.6
        {
          action:, number: random.rand(1..900), **(action == "review_requested" ? reviewer || { requested_team: { name: "Platform", slug: "platform" } } : {}),
          pull_request: {
            title: "Update the README", body: ("Closes #4" if random.rand < 0.6), user: user.call, merged:, merged_by: (user.call if merged), merged_at: ("2026-12-18T10:00:00Z" if merged),
            assignee: (user.call if random.rand < 0.2), milestone: ({ title: "v2", number: 2 } if random.rand < 0.1), labels: random.rand < 0.5 ? [ { name: "bug", color: "d73a4a" } ] : [], auto_merge: nil, draft: false
          }
        }
      when "issue_comment"
        { action:, issue: { number: 7, title: "It fails", **(random.rand < 0.4 ? { pull_request: { url: "https://api.github.com/repos/octocat/hello-world/pulls/7" } } : {}) }, comment: { body: "Same here", user: user.call } }
      else { action:, starred_at: "2026-12-18T10:00:00Z" }
      end

    organization &&= { organization: { login: "octo-org", id: 6811672 } }
    installation = { installation: { id: 2, node_id: "MDIz" } } if random.rand < 0.5
    [ { "x-github-event" => event, "x-github-delivery" => random.uuid }, { **payload, repository: { name: "hello-world", full_name: "octocat/hello-world" }, sender: user.call, **(organization || {}), **installation.to_h } ]
  end

  # https://docs.stripe.com/api/events/object and https://docs.stripe.com/api/invoices/object
  def stripe(random)
    type = %w[ invoice.paid invoice.paid invoice.payment_failed customer.subscription.updated payment_intent.succeeded ].sample(random:)
    subscription = "sub_#{random.hex(7)}" if random.rand < 0.7
    metadata = random.rand < 0.4 ? { order_id: random.rand(1000).to_s } : {}

    object =
      case type
      when /\Ainvoice/
        {
          object: "invoice", amount_due: 2900, amount_paid: type == "invoice.paid" ? 2900 : 0, customer_email: ("ana@example.com" if random.rand < 0.9), customer_name: "Ana Torres", currency: "usd", metadata:,
          subscription:, discount: nil, last_finalization_error: nil, next_payment_attempt: (1_797_000_000 if type != "invoice.paid"), lines: { object: "list", data: Array.new(random.rand(1..3)) { { amount: 900, description: "1 × Pro" } } }
        }
      when /subscription/ then { object: "subscription", status: %w[ active past_due ].sample(random:), current_period_end: 1_797_000_000, cancel_at: nil, metadata:, items: { data: [ { price: { nickname: nil, unit_amount: 2900 } } ] } }
      else { object: "payment_intent", amount: 2900, currency: "usd", last_payment_error: nil, metadata:, latest_charge: "ch_1", **(random.rand < 0.3 ? { next_action: nil } : {}) }
      end
    previous = { previous_attributes: random.rand < 0.5 ? { status: "trialing" } : { current_period_end: 1_794_000_000 } } if type.end_with?("updated")

    [ {}, { id: "evt_#{random.hex(12)}", object: "event", type:, created: 1_797_000_000, livemode: false, request: { id: ("req_1" if random.rand < 0.5), idempotency_key: nil }, data: { object:, **previous.to_h } } ]
  end

  # https://shopify.dev/docs/api/admin-rest/latest/resources/order
  def shopify(random)
    topic = %w[ orders/create orders/create orders/paid orders/cancelled products/update ].sample(random:)
    address = { city: "Curaçao", country: "Curaçao", zip: "00000", phone: ("+59991234567" if random.rand < 0.3) }
    headers = { "x-shopify-topic" => topic, "x-shopify-webhook-id" => random.uuid, "x-shopify-shop-domain" => "example.myshopify.com" }
    return [ headers, { id: 7, title: "Canvas tote", vendor: "Example", variants: [ { price: "32.00", sku: nil } ], image: nil } ] if topic == "products/update"

    from_the_till = random.rand < 0.2 # no customer, and nothing to ship
    number = random.rand(1001..9999)
    [ headers, {
      id: 5_741_203_000_000 + number, name: "##{number}", email: from_the_till ? "" : "chloe@example.com", total_price: "96.00", currency: "USD", financial_status: "paid", note: ("Ring twice" if random.rand < 0.1),
      cancel_reason: ("customer" if topic == "orders/cancelled"), customer: ({ first_name: "Chloe", last_name: "Nguyễn", default_address: address } unless from_the_till), discount_codes: random.rand < 0.2 ? [ { code: "WINTER", amount: "5.00" } ] : [],
      line_items: Array.new(random.rand(1..3)) { { title: "Canvas tote", quantity: 1, price: "32.00", properties: [] } }, **(from_the_till || random.rand < 0.15 ? {} : { shipping_address: address, billing_address: address })
    } ]
  end

  # Stores webhooks of one of these, half a minute apart, the last of them a minute ago. The block can change one.
  def stream_to(source, sender, size, random:, every: 30, **options)
    webhooks = Array.new(size) { |n| send(sender, random, **options).then { |headers, payload| [ headers, (block_given? ? yield(payload, n) : payload) ] } }
    last = Time.current - 1.minute

    Event.insert_all!(webhooks.each_with_index.map { |(headers, payload), n|
      at = last - (size - 1 - n) * every
      { source_id: source.id, headers: { "content-type" => "application/json", **headers }, body: payload.to_json, created_at: at, updated_at: at }
    }).pluck("id")
  end
end
