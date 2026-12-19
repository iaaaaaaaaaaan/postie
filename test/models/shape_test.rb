require "test_helper"
require "test_helpers/sender_streams"

class ShapeTest < ActiveSupport::TestCase
  include SenderStreams

  ENDLESS = { mode: "javascript", code: "while (true); return { text: body.sender.login }" }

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

      assert_equal [ path, moved_to, "text" ], [ lost.path, lost.moved_to, lost.read_as ]
      assert_equal events_without(path, ids.last(20)), lost.event_ids.sort
      assert_equal Event.find(lost.event_ids.min).created_at.to_i, lost.since.to_i
      assert_empty other.lost_fields
    end
  end

  test "a lost field goes when one of the topics without it has it again, and can be lost again" do
    connection = connect("sender.login")
    without = ->(payload, _) { payload.except(:sender) }
    stream_to(@source, :github, 100, random: Random.new(1))
    stream_to(@source, :github, 5, random: Random.new(2), &without)
    judge
    assert_equal 5, connection.lost_fields.sole.event_ids.size

    stream_to(@source, :github, 5, random: Random.new(2))
    judge
    assert_empty connection.lost_fields.reload

    stream_to(@source, :github, 12, random: Random.new(4), &without)
    judge
    assert_equal 12, connection.lost_fields.reload.sole.event_ids.size
  end

  test "a field that is back by the time postie looks is not lost" do
    connection = connect("sender.login")

    stream_to(@source, :github, 100, random: Random.new(1), only: %w[ push ]) { |payload, n| n.in?(90..97) ? payload.except(:sender) : payload }
    judge

    assert_empty connection.lost_fields
  end

  test "a field that is gone from one topic is not back with the others, and one that is gone from all is back with any" do
    connection = connect("sender.login")
    without_sender = ->(payload, _) { payload.except(:sender) }
    push, star = %w[ push ], %w[ star created ]

    send_next(40, push, star)
    send_next(5, push, &without_sender)
    send_next(5, star)
    judge
    assert_equal [ "push" ], connection.lost_fields.sole.topics

    send_next(5, push)
    judge
    assert_empty connection.lost_fields.reload

    send_next(2, push, star, push, star, push, star, &without_sender)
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
    send_next(2, push, star) { |payload, _| payload.except(:sender) }
    judge
    assert_equal [ "push", "star · created" ], connection.lost_fields.sole.topics.sort

    send_next(1, %w[ pull_request opened ])
    judge
    assert_empty connection.lost_fields.reload
  end

  test "each event counts once, however often postie looks" do
    connection = connect("sender.login")
    stream_to(@source, :github, 100, random: Random.new(1)) { |payload, n| n < 95 ? payload : payload.except(:sender) }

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
    stream_to(@source, :github, 200, random: Random.new(1)) { |payload, n| n < 100 ? payload : payload.except(:sender) }

    stub_const(Transform, :TIME_LIMIT, 10) do
      assert_equal 1, count_checks { judge }
    end
    assert_empty connection.lost_fields
  end

  test "a save of code that does not end settles nothing" do
    connection = connect("sender.login")
    stream_to(@source, :github, 60, random: Random.new(1)) { |payload, n| n < 54 ? payload : payload.except(:sender) }
    judge

    stub_const(Transform, :TIME_LIMIT, 10) { connection.update!(transform: ENDLESS) }

    assert_nil connection.lost_fields.sole.settled_at
  end

  test "one event that code takes too long for costs only its own blank" do
    connection = connect("sender.login")
    connection.update!(transform: { mode: "javascript", code: "if (body.slow) while (true); return { text: `By ${body.sender.login}` }" })
    ids = stream_to(@source, :github, 110, random: Random.new(1)) do |payload, n|
      n < 80 ? payload : payload.except(:sender).merge(actor: payload[:sender], **({ slow: true } if n == 95))
    end
    connection.versions.update_all(created_at: 1.week.ago)

    judge

    lost = connection.lost_fields.sole
    assert_equal [ "body.actor.login", ids.last(30).excluding(ids[95]) ], [ lost.moved_to, lost.event_ids.sort ]
  end

  test "a sample from postie, a request that was let in later and a repeat teach nothing" do
    connection = connect("sender.login")
    stream_to(@source, :github, 100, random: Random.new(1))
    let_in, samples, repeats = stream_to(@source, :github, 30, random: Random.new(2)) { |payload, _| payload.except(:sender) }.each_slice(10).to_a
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
    assert_equal [ "", "SMS · sent" ], @source.shapes.order(:topic).map(&:topic)
    assert_includes @source.shapes.find_by!(topic: "SMS · sent").fields, "body.From"

    topics = Source::Kind::ALL.to_h { |kind| [ kind.key, kind.sample.then { |sample| kind.topic(Webhook.new(headers: sample.headers, body: sample.body)) } ] }
    assert_equal({
      "github" => "push", "stripe" => "payment_intent.succeeded", "shopify" => "orders/create", "trello" => "createCard", "dropbox" => nil, "meta" => "page · feed",
      "asana" => "task · changed", "sns" => "Notification", "twilio" => "SMS", "uptime" => "down", "generic" => nil
    }, topics)
  end

  test "only what this message sent counts as a blank" do
    connection = connect("id")
    stream_to(@source, :github, 100, random: Random.new(1)) { |payload, n| n < 90 ? payload : payload.except(:sender) }
    judge
    assert_empty connection.lost_fields

    connection.update!(transform: reading("sender.login"))
    stream_to(@source, :github, 1, random: Random.new(2)) { |payload, _| payload.except(:sender) }
    judge
    assert_empty connection.lost_fields.sole.event_ids

    travel 1.hour do
      connection.lost_fields.reset
      stream_to(@source, :github, 2, random: Random.new(3)) { |payload, _| payload.except(:sender) }
      judge
      assert_equal 2, connection.lost_fields.sole.event_ids.size
    end
  end

  test "an error with one source leaves the others, and stays out of the log but for its class" do
    connect("sender.login")
    connection = Connection.create!(source: sources(:shop), destination: destinations(:deploys), transform: reading("total_price"))
    stream_to(@source, :github, 5, random: Random.new(1))
    stream_to(sources(:shop), :shopify, 100, random: Random.new(1)) { |payload, n| n < 90 ? payload : payload.except(:total_price) }
    Shape.insert!({ source_id: @source.id, topic: "", fields: { "body.sender" => [ "octocat" ] } })

    log = capture_log { Shape.judge }

    assert_includes log, "postie did not judge the events of source #{@source.id}: ArgumentError\n"
    assert_not_includes log, "octocat"
    assert_not_empty connection.lost_fields
  end

  test "a save that reads the field from its new place settles it, and a save that misses it again does not" do
    connection = connect("sender.login")
    stream_to(@source, :github, 100, random: Random.new(1)) { |payload, n| n < 95 ? payload : payload.except(:sender).merge(actor: payload[:sender]) }
    judge

    connection.update!(transform: reading("actor.login"))
    assert connection.lost_fields.sole.settled_at
    connection.update!(transform: { mode: "javascript", code: "return { text: `By ${body.sender?.login}` }" })
    assert_nil connection.lost_fields.reload.sole.settled_at
    connection.update!(transform: { mode: "javascript", code: "return { text: `By ${body.actor?.login}` }" })
    assert connection.lost_fields.reload.sole.settled_at
  end

  test "a message that goes back to what it was opens the alarm that a person closed, and counts from there" do
    connection = connect("sender.login")
    stream_to(@source, :github, 60, random: Random.new(1), only: %w[ push ]) { |payload, n| n < 54 ? payload : payload.except(:sender) }
    judge
    lost = connection.lost_fields.sole
    assert_equal 6, lost.event_ids.size

    lost.close
    connection.update!(transform: reading("sender.login", "ref"))
    assert lost.reload.closed_at

    connection.update!(transform: reading("ref"))
    assert lost.reload.closed_at
    connection.update!(transform: reading("sender.login"))
    assert_equal [ nil, nil, [] ], lost.reload.values_at(:settled_at, :closed_at, :event_ids)

    send_next(2, %w[ push ]) { |payload, _| payload.except(:sender) }
    judge
    assert_equal 2, lost.reload.event_ids.size
  end

  test "a message that was corrected for some kinds of events only opens the alarm with the first of the others" do
    connection = connect("sender.login")
    without = ->(payload, _) { payload.except(:sender) }
    send_next(40, %w[ push ], %w[ star created ])
    send_next(4, %w[ star created ], %w[ push ], &without)
    judge
    connection.update!(transform: { mode: "javascript", code: "return { text: headers['x-github-event'] === 'push' ? body.ref : `By ${body.sender.login}` }" })
    lost = connection.lost_fields.sole.tap(&:close)
    assert lost.settled_at

    send_next(1, %w[ push ], &without)
    judge
    assert lost.reload.closed_at

    send_next(1, %w[ star created ], &without)
    judge
    assert_equal [ nil, nil, [ Event.maximum(:id) ] ], lost.reload.values_at(:settled_at, :closed_at, :event_ids)
  end

  test "the last value of a field is rather an earlier one than an empty one, without a look at every event" do
    stream_to(@source, :github, 300, random: Random.new(1)) { |payload, n| { note: n == 250 ? "Leave it" : "", draft: false, ref: n } }
    values, newest = nil, Event.maximum(:id)

    assert_queries_count(6) { values = Shape::Judge.new(@source).last_values(%w[ body.note body.draft body.ref ], before: newest) }

    assert_equal({ "body.note" => "Leave it", "body.draft" => false, "body.ref" => 298 }, values)
  end

  test "a connection that moves to another source forgets what the first one lost" do
    connection = connect("sender.login")
    stream_to(@source, :github, 100, random: Random.new(1)) { |payload, n| n < 95 ? payload : payload.except(:sender) }
    judge

    assert_difference(-> { LostField.count }, -1) { connection.update!(source: sources(:shop)) }
  end

  private
    def judge = Shape::Judge.new(Source.find(@source.id)).judge

    def count_checks
      checks, missed = 0, Transform.method(:missed)
      Transform.define_singleton_method(:missed) { |*arguments| (checks += 1) && missed.call(*arguments) }
      yield
      checks
    ensure
      Transform.singleton_class.remove_method(:missed)
    end

    def reading(*paths)
      sending(*paths.flat_map { [ { path: "body.#{it}" }, " " ] })
    end

    # As if it had sent the same message all week.
    def connect(*paths)
      travel_to(1.week.ago) { Connection.create!(source: @source, destination: destinations(:deploys), transform: reading(*paths)) }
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
