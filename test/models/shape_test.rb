require "test_helper"
require "test_helpers/sender_streams"

class ShapeTest < ActiveSupport::TestCase
  include SenderStreams

  ENDLESS = { mode: "javascript", code: "while (true); return { text: body.sender.login }" }

  # GitHub calls the sender an actor, which no message here reads.
  RENAMED = ->(payload, _) { payload.except(:sender).merge(actor: payload[:sender]) }

  setup do
    Event.delete_all
    @source = sources(:github)
  end

  # Every optional field that a message can read, and fields that are always there.
  READS = {
    github: %w[
      sender.login organization.login installation.id requested_reviewer.login requested_team.name pull_request.merged_by.login pull_request.milestone.title pull_request.assignee.login
      pull_request.body pull_request.labels.*.name issue.pull_request.url commits.*.author.username head_commit.message comment.user.login repository.full_name
    ],
    stripe: %w[ data.object.subscription data.object.metadata.order_id data.previous_attributes.status data.object.next_action data.object.next_payment_attempt data.object.items.data.*.price.unit_amount request.id data.object.lines.data.*.description ],
    shopify: %w[ customer.first_name shipping_address.city shipping_address.phone customer.default_address.city note discount_codes.*.code line_items.*.title variants.*.price cancel_reason email ]
  }

  READS.each do |sender, paths|
    test "what varies between the events of #{sender} is no lost field" do
      connection = connect(*paths)

      3.times { |n| stream_to @source, sender, 200, random: Random.new(n) }
      judge

      assert_operator @source.shapes.find_by!(topic: "").last_event_id, :==, Event.maximum(:id)
      assert_empty connection.lost_fields
    end
  end

  {
    "GitHub calls the sender an actor" => [ :github, "body.sender.login", "body.actor.login", ->(payload) { payload.except(:sender).merge(actor: payload[:sender]) } ],
    "Stripe moves the subscription of an invoice" => [ :stripe, "body.data.object.customer_name", "body.data.object.parent.details.customer_name", ->(payload) {
      object = payload[:data][:object]
      object.key?(:customer_name) ? payload.deep_merge(data: { object: { parent: { details: { customer_name: object.delete(:customer_name) } } } }) : payload
    } ],
    "Shopify renames the total" => [ :shopify, "body.total_price", "body.current_total_price", ->(payload) { payload.key?(:total_price) ? payload.except(:total_price).merge(current_total_price: payload[:total_price]) : payload } ]
  }.each do |name, (sender, path, moved_to, change)|
    test "one lost field when #{name}" do
      connection = connect(path.delete_prefix("body."), "nothing.to.see")
      other = connect("id")

      ids = stream_to(@source, sender, 200, random: Random.new(1)) { |payload, n| n < 180 ? payload : change.call(payload) }
      judge
      lost = connection.lost_fields.sole

      assert_equal [ path, moved_to, [ "text" ] ], [ lost.path, lost.moved_to, lost.read_as ]
      assert_equal events_without(path, ids.last(20)), lost.event_ids.sort
      assert_equal Event.find(lost.event_ids.min).created_at.to_i, lost.since.to_i
      assert_empty other.lost_fields
    end
  end

  test "a lost field goes when one of the topics without it has it again, and can be lost again" do
    connection = connect("sender.login")
    stream_to(@source, :github, 100, random: Random.new(1))
    stream_to(@source, :github, 5, random: Random.new(2), &RENAMED)
    judge
    assert_equal 5, connection.lost_fields.sole.event_ids.size

    stream_to(@source, :github, 5, random: Random.new(2))
    judge
    assert_empty connection.lost_fields.reload

    stream_to(@source, :github, 12, random: Random.new(4)) { |payload, _| payload.except(:sender).merge(user: payload[:sender]) }
    judge
    assert_equal 12, connection.lost_fields.reload.sole.event_ids.size
  end

  test "a field that is back by the time postie looks is not lost" do
    connection = connect("sender.login")

    stream_to(@source, :github, 100, random: Random.new(1), only: %w[ push ]) { |payload, n| n.in?(90..97) ? RENAMED.call(payload, n) : payload }
    judge

    assert_empty connection.lost_fields
  end

  test "a field that is gone from one topic is not back with the others, and one that is gone from all is back with any" do
    connection = connect("sender.login")
    push, star = %w[ push ], %w[ star created ]

    send_next(100, push, star)
    send_next(5, push, &RENAMED)
    send_next(5, star)
    judge
    assert_equal [ "push" ], connection.lost_fields.sole.topics

    send_next(5, push)
    judge
    assert_empty connection.lost_fields.reload

    send_next(2, push, star, push, star, push, star) { |payload, _| payload.except(:sender).merge(user: payload[:sender]) }
    judge
    assert_equal [ "push", "star · created" ], connection.lost_fields.reload.sole.topics.sort
    send_next(1, star)
    judge
    assert_empty connection.lost_fields.reload
  end

  test "a field that left several topics is back with one that did not come in the meantime" do
    connection = connect("sender.login")
    push, star = %w[ push ], %w[ star created ]

    send_next(40, push, star)
    send_next(2, push, star, &RENAMED)
    judge
    assert_equal [ "push", "star · created" ], connection.lost_fields.sole.topics.sort

    send_next(1, %w[ pull_request opened ])
    judge
    assert_empty connection.lost_fields.reload
  end

  test "each event counts once, however often postie looks" do
    connection = connect("sender.login")
    stream_to(@source, :github, 100, random: Random.new(1)) { |payload, n| n < 95 ? payload : RENAMED.call(payload, n) }

    assert_changes(-> { @source.shapes.sum(:last_event_id) }) { judge }
    assert_no_changes(-> { [ @source.shapes.order(:id).map(&:attributes), connection.lost_fields.reload.map(&:attributes) ] }) { judge }
    assert_equal 5, connection.lost_fields.sole.event_ids.size
  end

  test "an event that just came waits, since one with a lower id can still be on its way" do
    stream_to(@source, :github, 3, random: Random.new(1))
    late = @source.events.create!(headers: {}, body: "{}")
    connect("sender.login")

    judge
    assert_operator @source.shapes.find_by!(topic: "").last_event_id, :<, late.id

    travel 10.seconds do
      judge
      assert_equal late.id, @source.shapes.find_by!(topic: "").last_event_id
    end
  end

  test "an event that postie does not judge is not looked at again" do
    connect("sender.login")
    wide, long, sample = stream_to(@source, :github, 3, random: Random.new(1))
    Event.find(wide).update!(body: (1..2_500).to_h { [ "field_#{it}", it ] }.to_json)
    Event.find(long).update!(body: { note: "x" * Shape::Judge::LARGEST }.to_json)
    Event.where(id: sample).update_all("headers = headers || '{\"user-agent\":\"postie\"}'")

    judge

    assert_equal sample, @source.shapes.find_by!(topic: "").last_event_id
    assert_no_changes(-> { @source.shapes.find_by!(topic: "").updated_at }) { travel(1.minute) { judge } }
  end

  test "code that does not end raises no alarm, and runs once for each look" do
    connection = connect("sender.login")
    connection.update!(transform: ENDLESS)
    stream_to(@source, :github, 200, random: Random.new(1)) { |payload, n| n < 100 ? payload : RENAMED.call(payload, n) }

    stub_const(Transform, :TIME_LIMIT, 10) do
      assert_equal 1, count_checks { judge }
    end
    assert_empty connection.lost_fields
  end

  test "a save of code that does not end settles nothing, and takes the offer for the message before away" do
    connection = connect("sender.login")
    stream_to(@source, :github, 60, random: Random.new(1)) { |payload, n| n < 54 ? payload : RENAMED.call(payload, n) }
    judge
    assert_predicate connection.lost_fields.sole.fix, :present?

    stub_const(Transform, :TIME_LIMIT, 10) { connection.update!(transform: ENDLESS) }

    assert_equal [ "unknown", {} ], connection.lost_fields.sole.values_at(:standing, :fix)
  end

  test "a new place that postie could not check is no offer" do
    connection = connect("sender.login")
    stream_to(@source, :github, 100, random: Random.new(1)) { |payload, n| n < 90 ? payload : payload.except(:sender).merge(actor: payload[:sender]) }

    stub_method(Transform, :compare, ->(_, _, cases, _) { [ nil ] * cases.size }) { judge }

    assert_equal [ "body.sender.login", "body.actor.login", {} ], connection.lost_fields.sole.values_at(:path, :moved_to, :fix)
  end

  test "one event that code takes too long for costs only its own blank" do
    connection = connect("sender.login")
    connection.update!(transform: { mode: "javascript", code: "if (body.slow) while (true); return { text: `By ${body.sender.login}` }" })
    ids = stream_to(@source, :github, 110, random: Random.new(1)) do |payload, n|
      n < 80 ? payload : payload.except(:sender).merge(actor: payload[:sender], **({ slow: true } if n == 95))
    end
    connection.versions.update_all(created_at: 1.week.ago)

    judge

    assert_equal ids.last(30).excluding(ids[95]), connection.lost_fields.find_by!(path: "body.sender.login").event_ids.sort
  end

  test "a sample from postie, a request that was let in later and a repeat teach nothing" do
    connection = connect("sender.login")
    stream_to(@source, :github, 100, random: Random.new(1))
    let_in, samples, repeats = stream_to(@source, :github, 30, random: Random.new(2), &RENAMED).each_slice(10).to_a
    Event.where(id: let_in).update_all(refused_at: Time.current)
    Event.where(id: repeats).update_all(repeat_of_id: Event.minimum(:id))
    Event.where(id: samples).update_all("headers = headers || '{\"user-agent\":\"postie\"}'")

    judge

    assert_empty connection.lost_fields
  end

  test "a form and a text have a shape too, and each kind of sender names its topics" do
    connect("From", "text")
    [ [ "From=%2B14155550100&MessageSid=SM1&AccountSid=AC1&MessageStatus=sent", "application/x-www-form-urlencoded" ], [ "The disk is full", "text/plain" ] ].each do |body, type|
      travel_to(1.minute.ago) { @source.receive(Webhook.new(body:, headers: { "content-type" => type })) }
    end
    judge
    assert_equal [ "", " 1", "SMS · sent" ], @source.shapes.order(:topic).map(&:topic)
    assert_includes @source.shapes.find_by!(topic: "SMS · sent").fields, "body.From"

    topics = Source::Kind::ALL.to_h { |kind| [ kind.key, kind.sample.then { |sample| kind.topic(Webhook.new(headers: sample.headers, body: sample.body)) } ] }
    assert_equal({
      "github" => "push", "stripe" => "payment_intent.succeeded", "shopify" => "orders/create", "trello" => "createCard", "dropbox" => nil, "meta" => "page · feed",
      "asana" => "task · changed", "sns" => "Notification", "twilio" => "SMS", "uptime" => "down", "generic" => nil
    }, topics)
  end

  test "a sender that postie does not know names its topics in a header or in the body" do
    {
      [ { "x-builds-event" => "Push Hook", "x-builds-event-uuid" => "7" }, { kind: "push" } ] => "Push Hook",
      [ { "x-event-key" => "repo:push" }, {} ] => "repo:push",
      [ { "x-forge-event" => "issues" }, { action: "opened" } ] => "issues · opened",
      [ { "ce-type" => "com.example.order", "content-type" => "application/json" }, {} ] => "com.example.order",
      [ {}, { type: "order.created", event: "x" } ] => "order.created",
      [ {}, { event: { id: 1 }, object_kind: "pipeline" } ] => "pipeline",
      [ {}, { action: "created" } ] => "created",
      [ {}, { app: "api" } ] => nil
    }.each do |(headers, body), topic|
      found = Source::Kind.find("generic").topic(Webhook.new(headers:, body: body.to_json))
      topic ? assert_equal(topic, found) : assert_nil(found)
    end
  end

  PUSH = { user_name: "Ana", ref: "refs/heads/main", commits: [ { id: "a1", message: "Fix the parser" } ], project: { id: 7, name: "api" } }
  PIPELINE = { attributes: { id: 31, status: "failed", duration: 63, source: "push" }, builds: [ { id: 380, stage: "test" } ], project: { id: 7, name: "api" } }

  # How a sender that postie does not know can name its events, or not.
  {
    "in a header" => ->(kind) { { "x-builds-event" => "#{kind} Hook" } },
    "nowhere" => ->(_) { {} }
  }.each do |place, named|
    test "another kind of event is no change of the shape when its sender names it #{place}" do
      [ [ PUSH, PIPELINE ], [ PIPELINE, PUSH ] ].each do |usual, new|
        source = Source.create!(name: "Builds")
        connection = connect("user_name", "attributes.status", "commits.0.message", source:)
        send_as = ->(payload, count) { count.times { receive(source, payload, named.call(payload == PUSH ? "Push" : "Pipeline")) } }

        send_as.call(usual, 40)
        send_as.call(new, 12)
        Shape::Judge.new(source).judge
        10.times { [ PUSH, PIPELINE ].each { |payload| send_as.call(payload, 1) } }
        Shape::Judge.new(source).judge

        assert_empty connection.lost_fields
      end
    end
  end

  test "a field that changes its name is lost also where no event has a name" do
    source = Source.create!(name: "Deploys")
    connection = connect("by", source:)
    deploy = { app: "api", stage: "production", version: "1.2.0" }

    40.times { receive(source, { **deploy, by: "octocat" }) }
    5.times { receive(source, { **deploy, author: "octocat" }) }
    Shape::Judge.new(source).judge

    lost = connection.lost_fields.sole
    assert_equal [ "body.by", "body.author", 5 ], [ lost.path, lost.moved_to, lost.event_ids.size ]
  end

  # At first some stars look like comments, and later all of them look like no other event.
  test "a kind of event without a name that gets a look of its own loses no field" do
    connection = connect("starred_at", "comment.body")

    stream_to(@source, :github, 250, random: Random.new(90_000)) { |payload, _| payload.except(:action) }
    Event.update_all("headers = '{}'")
    judge

    assert_operator @source.shapes.unnamed.count, :>, 1
    assert_empty connection.lost_fields
  end

  test "events without a name go by the fields that they share" do
    push = { ref: "main", commits: [ { id: "a1" } ], by: "Ana" }
    {
      [ { title: "a", text: "b" }, { title: "a", body: "b" } ] => 1, [ { text: "a" }, { message: "a" } ] => 2, [ push, push.merge(commits: []) ] => 1,
      [ push, { status: "failed", by: "Ana" } ] => 2, [ "The disk is full", "The disk is empty" ] => 1, [ "The disk is full", { text: "a" } ] => 2
    }.each do |bodies, looks|
      source = Source.create!(name: "Any")
      connect("id", source:)
      bodies.each { receive(source, it) }
      Shape::Judge.new(source).judge

      assert_equal looks, source.shapes.unnamed.count, bodies
    end
  end

  test "items of a watched URL lack a field now and then, which is no alarm, and lose one, which is" do
    source = Watch.for_new_source(name: "Deploys", url: "https://example.com/deploys.json").tap(&:save!).source
    connection = connect("author.login", "summary", source:)
    look = ->(numbers, author:) do
      items = numbers.map do |n|
        item = { id: n, title: "Deploy #{n}", environment: "production", author => { login: %w[ ana ben chloe ][n % 3] }, summary: "Fix #{n}", note: "Second try" }
        item.except(*(:summary if n % 10 == 4 || (56..59).cover?(n)), *(:note if n < 56))
      end
      Watch::Listing.of(JSON.generate(items), id_path: "id").items.reverse_each { |item| receive(source, JSON.parse(item.body)).update!(headers: {}) }
      Shape::Judge.new(source).judge
    end

    12.times { |n| look.(n * 5...(n + 1) * 5, author: :author) }
    assert_empty connection.lost_fields

    look.(60...70, author: :creator)
    assert_equal "body.creator.login", connection.lost_fields.sole.fix["body.author.login"]
  end

  test "a sender with more kinds of events than postie keeps raises no alarm for those" do
    source = Source.create!(name: "Builds")
    connection = connect("note", source:)

    stub_const(Shape, :TOPICS, 1) do
      stub_const(Shape, :LOOKS, 1) do
        40.times { receive(source, { type: "a", note: "Hello" }) }
        40.times { |n| receive(source, { type: "kind #{n}", id: n }) }
        40.times { |n| receive(source, { "look_#{n}" => 1 }) }
        2.times { Shape::Judge.new(source).judge }
      end
    end

    assert_empty connection.lost_fields
    assert_equal [ "", " 1", "a" ], source.shapes.order(:topic).map(&:topic)
  end

  test "only what this message sent counts as a blank" do
    connection = connect("id")
    stream_to(@source, :github, 100, random: Random.new(1)) { |payload, n| n < 90 ? payload : RENAMED.call(payload, n) }
    judge
    assert_empty connection.lost_fields

    connection.update!(transform: reading("sender.login"))
    stream_to(@source, :github, 1, random: Random.new(2), &RENAMED)
    judge
    assert_empty connection.lost_fields.sole.event_ids

    travel 1.hour do
      connection.lost_fields.reset
      stream_to(@source, :github, 2, random: Random.new(3), &RENAMED)
      judge
      assert_equal 2, connection.lost_fields.sole.event_ids.size
    end
  end

  test "an error with one source leaves the others, and stays out of the log but for its class" do
    connect("sender.login")
    connection = Connection.create!(source: sources(:shop), destination: destinations(:deploys), transform: reading("total_price"))
    stream_to(@source, :github, 5, random: Random.new(1))
    stream_to(sources(:shop), :shopify, 100, random: Random.new(1)) { |payload, n| n < 90 ? payload : payload.except(:total_price).merge(current_total_price: payload[:total_price]) }
    Shape.insert!({ source_id: @source.id, topic: "", fields: { "body.sender" => [ "octocat" ] } })

    log = capture_log { Shape.judge }

    assert_includes log, "postie did not judge the events of source #{@source.id}: ArgumentError\n"
    assert_not_includes log, "octocat"
    assert_not_empty connection.lost_fields
  end

  test "a field that goes without a replacement is missed after a day, and one that comes in runs is not" do
    connection = connect("sender.login")
    without = ->(payload, _) { payload.except(:sender) }
    stream_to(@source, :github, 100, random: Random.new(1), only: %w[ push ])
    stream_to(@source, :github, 29, random: Random.new(2), only: %w[ push ], every: 1.hour, &without)
    judge
    assert_empty connection.lost_fields

    stream_to(@source, :github, 1, random: Random.new(3), only: %w[ push ], &without)
    judge
    assert_equal 30, connection.lost_fields.sole.event_ids.size
  end

  test "labels that come with some alerts are no lost fields, also when alerts of one kind come in storms" do
    source = Source.create!(name: "Alerts")
    connection = connect("labels.service", "labels.instance", "labels.device", source:)
    kinds = [ { name: "HighCPU", instance: "web-1" }, { name: "Errors", service: "api" }, { name: "Disk", instance: "db-1", device: "sda1" } ]
    random = Random.new(1)

    12.times do
      kinds.sample(random:).then { |labels| random.rand(1..15).times { receive(source, { receiver: "postie", status: "firing", labels: }) } }
      Shape::Judge.new(source).judge
      assert_empty connection.lost_fields.reload
    end
  end

  # ---------- when a message is whole again ----------

  SHAPE_RULE = { id: "f1", type: "filter", match: "all", rules: [ { value: { path: "body.customer.login", fns: [] }, op: "is not empty" } ] }
  ORDERS = %w[ ana ben chloe dana emil fay ].each_with_index.map { |login, n| { login:, id: 70 + n, email: "#{login}@example.com" } }

  # The judgment that closes an alarm is the one that opened it, on the same output: what the message sends now for an
  # event, next to what it sent for the same event while the field was there. A save after which postie would still
  # count a blank there is no fix. Each edit here goes to both judgments, which have to agree, after the save and after
  # the next events.
  WHOLE = [ "the offered fix", "the right field, written another way", "a text for when it is empty", "no name at all" ] # by the edit; the rest leave a blank
  TEXT_HELPER = "\nfunction text(value) {\n  if (value == null) return \"\"\n  return typeof value === \"object\" ? JSON.stringify(value) : String(value)\n}"
  code = ->(source) { { "mode" => "javascript", "code" => source } }
  # By the name of the buyer, which no order has, or else this text.
  if_empty = ->(text) { sending("By ", { path: "body.buyer.name" }, " paid ", { path: "body.n" }).tap { it["steps"][0]["fields"]["text"][1]["value"]["fns"] = [ { "fn" => "fallback", "value" => text } ] } }
  {
    "code from steps, with its text()" => [ code.("return { text: `By ${text(body?.customer?.login)} paid ${text(body?.n)}` }#{TEXT_HELPER}"), {
      "a typo" => code.("return { text: `By ${text(body?.buyr?.login)} paid ${text(body?.n)}` }#{TEXT_HELPER}"),
      "a field that is not there" => code.("return { text: `By ${text(body?.buyer?.name)} paid ${text(body?.n)}` }#{TEXT_HELPER}"),
      "the right field, written another way" => code.("return { text: `By ${text(body[\"buyer\"][\"login\"])} paid ${text(body?.n)}` }#{TEXT_HELPER}"),
      "a text for when it is empty" => code.("return { text: `By ${text(body?.buyer?.name) || \"someone\"} paid ${text(body?.n)}` }#{TEXT_HELPER}"),
      "no name at all" => code.("return { text: `Paid ${text(body?.n)}` }#{TEXT_HELPER}")
    } ],
    "code with || ''" => [ code.("return { text: `By ${body.customer?.login || ''} paid ${body.n}` }"), {
      "a typo" => code.("return { text: `By ${body.buyr?.login || ''} paid ${body.n}` }"),
      "a field that is not there" => code.("return { text: `By ${body.buyer?.name || ''} paid ${body.n}` }")
    } ],
    "code with ?? ''" => [ code.("return { text: `By ${body.customer?.login ?? ''} paid ${body.n}` }"), {
      "a typo" => code.("return { text: `By ${body.buyr?.login ?? ''} paid ${body.n}` }")
    } ],
    "code that reads two fields" => [ code.("return { text: `${body.customer?.login || ''} <${body.customer?.email || ''}>` }"), {
      "half of the fix" => code.("return { text: `${body.buyer?.login || ''} <${body.customer?.email || ''}>` }"),
      "a typo in the other half" => code.("return { text: `${body.buyer?.login || ''} <${body.buyer?.mail || ''}>` }"),
      "a typo in both halves" => code.("return { text: `${body.buyr?.login || ''} <${body.buyr?.email || ''}>` }")
    } ],
    "steps" => [ sending("By ", { path: "body.customer.login" }, " paid ", { path: "body.n" }), {
      "a typo" => sending("By ", { path: "body.buyer.logn" }, " paid ", { path: "body.n" }),
      "a field that is not there" => sending("By ", { path: "body.buyer.name" }, " paid ", { path: "body.n" }),
      "an empty text for when it is empty" => if_empty.(""),
      "a text for when it is empty" => if_empty.("someone"),
      "no name at all" => sending("Paid ", { path: "body.n" })
    } ]
  }.each do |name, (message, edits)|
    test "a save of #{name} is whole exactly when the judgment that opened the alarm finds no blank" do
      source, connection = order_source(message)
      orders(source, 40..45) { |order| order.except(:customer).merge(buyer: order[:customer]) }
      lost = connection.lost_fields.reload
      fix = lost.find(&:missed?).fix
      assert_operator fix.size, :>=, 1
      next_orders = 46

      { **edits, "the offered fix" => Transform.move(message, fix), "the offered fix, and then a typo" => JSON.parse(Transform.move(message, fix).to_json.gsub("buyer?.login", "buyr?.login").gsub("buyer.login", "buyer.logn")), "the message from before" => message }.each do |edit, transform|
        connection.update!(transform:)
        assert_agree source, connection, message, "#{edit}, saved", whole: WHOLE.include?(edit)

        orders(source, next_orders..next_orders + 2) { |order| order.except(:customer).merge(buyer: order[:customer]) }
        next_orders += 3
        assert_agree source, connection, message, "#{edit}, three events later", whole: WHOLE.include?(edit)
      end
    end
  end

  test "a save of code for an endpoint that sends null is whole exactly when the judgment that opened the alarm finds no blank" do
    message = { "mode" => "javascript", "code" => "return { body: { who: body.customer?.login ?? null, n: body.n } }" }
    source, connection = order_source(message, destination: Destination::Http.create!(name: "orders", url: "https://api.example.com/orders"))
    orders(source, 40..45) { |order| order.except(:customer).merge(buyer: order[:customer]) }
    fix = connection.lost_fields.reload.find(&:missed?).fix

    { "a typo" => { "mode" => "javascript", "code" => "return { body: { who: body.buyr?.login ?? null, n: body.n } }" }, "the offered fix" => Transform.move(message, fix) }.each do |edit, transform|
      connection.update!(transform:)
      assert_agree source, connection, message, edit, whole: WHOLE.include?(edit)
    end
  end

  # Each message fails in its own way when only the text reads the new field.
  {
    "code that asks for the object first" => { mode: "javascript", code: "if (!body.customer) return null\nreturn { text: `By ${body.customer.login}` }" },
    "code that asks for another field of it" => { mode: "javascript", code: "return body.customer?.email ? { text: `By ${body.customer.login}` } : null" },
    "code with a name for the object" => { mode: "javascript", code: "const c = body.customer\nif (!c) return null\nreturn { text: `By ${c.login}` }" },
    "a rule that the object is not empty" => [ "body.customer", "is not empty" ],
    "a rule that another field of it is not empty" => [ "body.customer.email", "is not empty" ],
    "a rule about another field of it" => [ "body.customer.email", "ends with", "@example.com" ]
  }.each do |name, message|
    test "the fix of #{name} sends what it sent, and half of it is not whole" do
      transform = message.is_a?(Hash) ? message : sending("By ", { path: "body.customer.login" }).tap { it["steps"].unshift(rule(*message)) }
      source, connection = order_source(transform)
      orders(source, 40..45) { |order| order.except(:customer).merge(buyer: order[:customer]) }
      lost = connection.lost_fields.reload
      assert_equal 6, lost.flat_map(&:event_ids).uniq.size

      fix = lost.find(&:missed?).fix
      connection.update!(transform: JSON.parse(transform.to_json.gsub("body.customer.login", "body.buyer.login").gsub("{c.login}", "{body.buyer.login}")))
      assert lost.reload.any?(&:missed?)
      connection.update!(transform: Transform.move(transform, fix))
      assert_equal [ true ], lost.reload.map(&:settled?).uniq

      assert_equal "By dana", Transform.run(connection.transform, source.events.order(:id).last.envelope, "slack").payload["text"]
    end
  end

  {
    "a guard that still reads the old field, in steps" => [ sending("By ", { path: "body.customer.login" }).tap { it["steps"].unshift(JSON.parse(SHAPE_RULE.to_json)) },
      sending("By ", { path: "body.buyer.login" }).tap { it["steps"].unshift(JSON.parse(SHAPE_RULE.to_json)) } ],
    "the other field of the object, in code" => [ { "mode" => "javascript", "code" => "return { text: `${body.customer.login} <${body.customer.email}>` }" },
      { "mode" => "javascript", "code" => "return { text: `${body.buyer.login} <${body.customer?.email}>` }" } ]
  }.each do |name, (message, half)|
    test "after half of a fix by hand, postie offers the rest: #{name}" do
      source, connection = order_source(message)
      orders(source, 40..45) { |order| order.except(:customer).merge(buyer: order[:customer]) }

      connection.update!(transform: half)
      rest = connection.lost_fields.reload.find(&:missed?).fix
      assert_not_empty rest

      connection.update!(transform: Transform.move(half, rest))
      assert_equal [ true ], connection.lost_fields.reload.map(&:settled?).uniq
      assert_equal Transform.run(message, Event.new(source:, id: 1, headers: {}, created_at: Time.current, body: ORDERS[3].then { { type: "order.paid", n: 1, customer: it } }.to_json).envelope, "slack").payload,
        Transform.run(connection.transform, source.events.order(:id).last.envelope, "slack").payload
    end
  end

  test "code that postie cannot change for the new place gets no fix" do
    _, connection = order_source({ mode: "javascript", code: "if (!('customer' in body)) return null\nreturn { text: `By ${body.customer.login}` }" }) do |source|
      orders(source, 40..45) { |order| order.except(:customer).merge(buyer: order[:customer]) }
    end

    assert_equal [ [ "body.buyer", {} ], [ "body.buyer.login", {} ] ], connection.lost_fields.map { [ it.moved_to, it.fix ] }.sort_by(&:first)
  end

  test "a field that moves again has its fix in the last place" do
    source, connection = order_source(sending("By ", { path: "body.customer.login" }))

    %i[ buyer purchaser ].each_with_index do |name, n|
      orders(source, 40 + 10 * n..45 + 10 * n) { |order| order.except(:customer).merge(name => order[:customer]) }
      assert_equal "body.#{name}.login", connection.lost_fields.reload.sole.fix["body.customer.login"]
    end
  end

  test "a new field with which the message would lose something in other events is no fix, and no save with it is whole" do
    connection = connect("sender.login")
    send_next(40, %w[ push ], %w[ star created ])
    send_next(4, %w[ push ], &RENAMED)
    send_next(4, %w[ star created ])
    judge
    assert_equal [ "body.actor.login", {} ], connection.lost_fields.sole.values_at(:moved_to, :fix)

    connection.update!(transform: reading("actor.login"))
    assert_predicate connection.lost_fields.reload.sole, :failing?

    connection.update!(transform: sending("By ", { path: "body.actor.login" }))
    assert_predicate connection.lost_fields.reload.sole, :blank?

    connection.update!(transform: { mode: "javascript", code: "return { text: `By ${(body.actor || body.sender).login}` }" })
    assert_predicate connection.lost_fields.reload.sole, :settled?
  end

  test "a message that a person saved is whole only when it sends something for the events without the field" do
    source, connection = order_source(sending("By ", { path: "body.customer.login" }))
    orders(source, 40..45) { |order| order.except(:customer).merge(buyer: order[:customer], paid: order[:n] > 50) }
    paid = { mode: "javascript", code: "return body.paid ? { text: `By ${body.buyer.login}` } : null" }

    { "return null" => "silent", "return { text: body.buyer.login.name.first }" => "failing", "return { text: `By ${body.buyer.name}` }" => "blank", "return { text: `By ${body.buyer.login}` }" => "settled", paid[:code] => "silent" }.each do |code, standing|
      connection.update!(transform: { mode: "javascript", code: })
      assert_equal standing, connection.lost_fields.reload.sole.standing, code
    end

    orders(source, 51..53) { |order| order.except(:customer).merge(buyer: order[:customer], paid: true) }
    assert_predicate connection.lost_fields.reload.sole, :settled?
  end

  test "an event that a rule would have dropped anyway did not go missing" do
    source, connection = order_source(sending("Hello").tap { it["steps"].unshift(rule("body.customer.login", "is", "ana")) })

    orders(source, 40..51) { |order| order.except(:customer).merge(buyer: order[:customer]) }

    assert_equal 2, connection.lost_fields.sole.event_ids.size
  end

  test "a save that reads the field from its new place settles it, and a save that misses it again does not" do
    connection = connect("sender.login")
    stream_to(@source, :github, 100, random: Random.new(1)) { |payload, n| n < 95 ? payload : payload.except(:sender).merge(actor: payload[:sender]) }
    judge

    connection.update!(transform: reading("actor.login"))
    assert_predicate connection.lost_fields.sole, :settled?
    connection.update!(transform: { mode: "javascript", code: "return { text: `By ${body.sender?.login}` }" })
    assert_equal [ [ "body.sender", "missed" ], [ "body.sender.login", "missed" ] ], connection.lost_fields.reload.pluck(:path, :standing).sort
    connection.update!(transform: { mode: "javascript", code: "return { text: `By ${body.actor?.login}` }" })
    assert_equal %w[ settled settled ], connection.lost_fields.reload.map(&:standing)
  end

  test "a message that goes back to what it was opens the alarm that a person closed, and counts from there" do
    connection = connect("sender.login")
    stream_to(@source, :github, 60, random: Random.new(1), only: %w[ push ]) { |payload, n| n < 54 ? payload : RENAMED.call(payload, n) }
    judge
    lost = connection.lost_fields.sole
    assert_equal 6, lost.event_ids.size

    lost.close
    connection.update!(transform: reading("sender.login", "ref"))
    assert lost.reload.closed_at

    connection.update!(transform: reading("ref"))
    assert lost.reload.closed_at
    connection.update!(transform: reading("sender.login"))
    assert_equal [ "missed", nil, [] ], lost.reload.values_at(:standing, :closed_at, :event_ids)

    send_next(2, %w[ push ], &RENAMED)
    judge
    assert_equal 2, lost.reload.event_ids.size
  end

  test "an alarm that a person closed stays closed while postie cannot tell how the message does" do
    connection = connect("sender.login")
    send_next(40, %w[ push ])
    send_next(4, %w[ push ], &RENAMED)
    judge
    connection.update!(transform: sending({ path: "body.actor.login" }, " is the sender"))
    lost = connection.lost_fields.find_by!(path: "body.sender.login").tap(&:close)

    stub_method(Transform, :compare, ->(_, _, cases, _) { cases.map { nil } }) do
      send_next(2, %w[ push ], &RENAMED)
      judge
    end

    assert_predicate lost.reload, :settled?
    assert lost.closed_at
  end

  test "a message that was whole is not whole any more once a person changes it and postie cannot tell" do
    connection = connect("sender.login")
    send_next(40, %w[ push ])
    send_next(4, %w[ push ], &RENAMED)
    judge
    connection.update!(transform: reading("actor.login"))
    lost = connection.lost_fields.find_by!(path: "body.sender.login").tap(&:close)
    assert_predicate lost, :settled?

    { missed: ->(_, cases, _) { cases.map { nil } }, compare: ->(_, _, cases, _) { cases.map { nil } } }.each do |question, no_answer|
      stub_method(Transform, question, no_answer) { connection.update!(transform: sending({ path: "body.actor.login" }, " #{question}")) }
      assert_equal [ "unknown", nil ], lost.reload.values_at(:standing, :closed_at)

      send_next(1, %w[ push ], &RENAMED)
      judge
      assert_predicate lost.reload, :settled?
    end
  end

  test "a message that was corrected for some kinds of events only still misses the field in the others" do
    connection = connect("sender.login")
    send_next(40, %w[ push ], %w[ star created ])
    send_next(4, %w[ star created ], %w[ push ], &RENAMED)
    judge

    connection.update!(transform: { mode: "javascript", code: "return { text: headers['x-github-event'] === 'push' ? body.ref : `By ${body.sender.login}` }" })
    lost = connection.lost_fields.find_by!(path: "body.sender.login").tap(&:close)
    assert_equal [ "missed", 8 ], [ lost.standing, lost.event_ids.size ]
  end

  test "a field of a rare kind of event is missed, however many others came since, and by its last text" do
    connection = connect("repair")
    send_next(60, %w[ star created ]) { |_, n| { number: n, repair: n == 59 ? "" : "Restart #{n}" } }
    judge
    2.times { send_next(400, %w[ push ]).then { judge } }
    send_next(3, %w[ star created ]) { |_, n| { number: n, remedy: "Restart #{n}" } }
    judge

    lost = connection.lost_fields.sole
    assert_equal [ [ "text" ], 3 ], [ lost.read_as, lost.event_ids.size ]
    assert_equal "Restart 58", Event.find(lost.last_had_id).payload["repair"]
  end

  test "a lost field goes with the last event that had it, and new events without it do not bring it back" do
    connection, other = connect("sender.login"), connect("sender.login")
    stream_to(@source, :github, 100, random: Random.new(1), only: %w[ push ]) { |payload, n| n < 95 ? payload : RENAMED.call(payload, n) }
    judge
    connection.lost_fields.sole.close
    last_had = Event.find(other.lost_fields.sole.last_had_id)

    travel_to last_had.created_at + 90.days
    Event.expire
    assert_equal 2, LostField.count

    travel 1.second
    Event.expire
    assert_empty LostField.all
    send_next(5, %w[ push ], &RENAMED)
    judge
    assert_empty LostField.all
  end

  test "a connection that moves to another source forgets what the first one lost" do
    connection = connect("sender.login")
    stream_to(@source, :github, 100, random: Random.new(1)) { |payload, n| n < 95 ? payload : RENAMED.call(payload, n) }
    judge

    assert_difference(-> { LostField.count }, -1) { connection.update!(source: sources(:shop)) }
  end

  private
    def judge = Shape::Judge.new(Source.find(@source.id)).judge

    def count_checks(&block)
      checks, missed = 0, Transform.method(:missed)
      stub_method(Transform, :missed, ->(*arguments) { (checks += 1) && missed.call(*arguments) }, &block)
      checks
    end

    def stub_method(owner, name, with)
      owner.define_singleton_method(name, &with)
      yield
    ensure
      owner.singleton_class.remove_method(name)
    end

    # Half a minute after the one before.
    def receive(source, payload, headers = {})
      at = (source.events.maximum(:created_at) || 1.day.ago) + 30.seconds
      source.events.create!(headers: { "content-type" => "application/json", **headers }, body: payload.to_json, created_at: at)
    end

    # Whether the message is whole, and the alarm of the connection settled, exactly when none of the newest events
    # without the field has a blank, by the judgment that opened it: a message that sends what `message` sent for the event
    # while it had the field, and what the connection sends now without it.
    def assert_agree(source, connection, message, edit, whole:)
      kind = connection.destination.kind
      lost = connection.lost_fields.reload.to_a
      counted = source.events.order(id: :desc).first(20).select { it.payload.key?("buyer") }.first(6)

      blanks = counted.select do |event|
        before = Transform.run(message, as_before(event).envelope, kind)
        now = Transform.run(connection.transform, event.envelope, kind)
        opened?(lost.map(&:path), event, before, now, kind)
      end

      assert_equal [ whole, whole ], [ blanks.empty?, lost.all?(&:settled?) ], "#{edit}: #{lost.map { [ it.path, it.standing ] }}, #{blanks.size} of #{counted.size} counted events still have a blank"
    end

    def as_before(event)
      Event.new(source: event.source, id: event.id, headers: event.headers, created_at: event.created_at, body: event.payload.then { |payload| payload.except("buyer").merge("customer" => payload["buyer"]) }.to_json)
    end

    def opened?(paths, event, before, now, kind)
      return true unless now.is_a?(Transform::Sent)

      there = paths.map { "body#{it.delete_prefix("body").gsub(".", "?.")} !== undefined" }.join(" || ")
      replay = { "mode" => "javascript", "code" => "return #{there} ? #{before.payload.to_json} : #{now.payload.to_json}" }
      values = paths.index_with { as_before(event).payload.dig(*it.split(".").drop(1)) }
      Transform.missed(replay, [ [ event.envelope, values ] ], kind).sole&.value?("text")
    end

    # Orders of a shop, and the connection that sends `transform` for each. The block can change the events that follow.
    def order_source(transform, destination: destinations(:deploys))
      source = Source.create!(name: "Orders")
      connection = travel_to(1.week.ago) { Connection.create!(source:, destination:, transform:) }
      orders(source, 0...40)
      yield source if block_given?

      [ source, connection ]
    end

    def orders(source, numbers)
      numbers.each { |n| { type: "order.paid", n:, customer: ORDERS[n % 6] }.then { receive(source, block_given? ? yield(it) : it) } }
      Shape::Judge.new(source).judge
    end

    def rule(path, op, right = nil)
      { "id" => "f1", "type" => "filter", "match" => "all", "rules" => [ { "value" => { "path" => path, "fns" => [] }, "op" => op, "right" => right }.compact ] }
    end

    def reading(*paths)
      sending(*paths.flat_map { [ { path: "body.#{it}" }, " " ] })
    end

    # As if it had sent the same message all week.
    def connect(*paths, source: @source)
      travel_to(1.week.ago) { Connection.create!(source:, destination: destinations(:deploys), transform: reading(*paths)) }
    end

    def send_next(size, *topics, &change)
      topics.each do |topic|
        travel 1.hour
        stream_to(@source, :github, size, random: Random.new(1), only: topic, &change)
      end
    end

    def events_without(path, ids)
      topics = Event.find(ids).group_by { Shape::Seen.of(it).topic }
      topics.values.flatten.select { |event| (event.payload.dig("data", "object") || event.payload).keys.intersect?(%w[ actor parent current_total_price ]) }.map(&:id).sort
    end
end
