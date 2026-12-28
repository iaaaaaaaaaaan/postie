require "test_helper"
require "test_helpers/delivery_test_helper"
require "test_helpers/sender_streams"

class LostFieldTest < ActiveSupport::TestCase
  include DeliveryTestHelper, SenderStreams

  PATH = "body.sender.login"

  setup do
    freeze_time
    @connection = Connection.create!(source: sources(:github), destination: destinations(:deploys), transform: sending({ path: PATH }))
  end

  test "a field is lost with the third event in a row without it, after 30 with it, and since the first of the three" do
    receive "+" * 30, "--"
    assert_empty LostField.all

    travel 1.hour
    receive "-"
    receive "-"
    assert_equal [ [ PATH, [ "push" ], (1.hour + 3.seconds).ago ] ], LostField.pluck(:path, :topics, :since)
  end

  test "a field that fewer than 30 events had is not known well enough" do
    receive "+" * 29, "-" * 50

    assert_empty LostField.all
  end

  test "a field that comes only sometimes is never lost" do
    random = Random.new(1)

    [ 0.5, 0.9 ].each { |share| receive(*Array.new(200) { random.rand < share ? "+" : "-" }, topic: "#{share} of them") { assert_empty LostField.all } }
  end

  test "one event in a hundred without the field is no sign that it comes only sometimes, and one in fifty is" do
    receive "+" * 49, "-", "+" * 49, "-", "+" * 5, "---"
    assert_empty LostField.all

    receive "+" * 99, "-", "+" * 5, "---", topic: "star"
    assert_equal [ [ "star" ] ], LostField.pluck(:topics)
  end

  test "an event that a person sends again counts once" do
    receive "+" * 30
    odd = receive("-").sole
    2.times do
      Delivery.where(id: odd).send_second_time(by: users(:one))
      odd = finish(odd.reload.resend, "-")
    end
    assert_empty LostField.all

    receive "--"
    assert_equal 1, LostField.count
  end

  test "a field is lost also when nothing goes out without it, as when a rule asks for it" do
    receive "+" * 30
    receive "---", status: :skipped

    assert_equal 1, LostField.count
  end

  test "a field is lost also when old and new events came in turns before, once as many came without it" do
    receive "+" * 60, "+-" * 20, "-" * 40

    assert_equal 1, LostField.count
  end

  [ 'body.say "hi"', 'body.C:\\temp' ].each do |path|
    test "a field is lost also when its name has a quote or a backslash, as #{path} has" do
      @connection.update!(transform: sending({ path: }))
      receive "+" * 30, "---", path: path

      assert_equal [ path ], LostField.pluck(:path)
      assert_equal [ [ "delivered", 3 ] ], LostField.outcomes(LostField.all)[@connection.id].map { |status, count, _| [ status, count ] }
    end
  end

  test "each kind of event is looked at alone, also the one without a name, and a field is back when all of them have it" do
    receive "+" * 30, topic: nil
    receive "+" * 30
    receive "---", topic: "star"
    assert_empty LostField.all

    receive "---", topic: nil
    receive "---"
    assert_equal [ [ [ nil, "push" ], 5.seconds.ago ] ], LostField.pluck(:topics, :since)

    receive "+", topic: nil
    assert_equal [ [ "push" ] ], LostField.pluck(:topics)
    receive "+"
    assert_empty LostField.all
  end

  test "an event whose message did not look for the field says nothing" do
    receive "+" * 30, "  - -  "
    assert_empty LostField.all

    receive "-"
    assert_equal 1, LostField.count
  end

  test "a field that a person closed stays closed for each kind of event and after an older event, until a newer one has it" do
    old, * = receive "+" * 40
    receive "+" * 30, topic: "star"
    receive "---"
    LostField.close LostField.all
    receive "---", topic: "star"
    %i[ pending delivered ].each { Delivery.find(old.id).update!(status: it) }
    assert_equal %w[ push star ], LostField.sole.topics
    assert_predicate LostField.sole, :closed_at?

    receive "+", topic: "star"
    receive "+"
    assert_empty LostField.all
    receive "-----"
    assert_not_predicate LostField.sole, :closed_at?
  end

  test "a save ends what the message does without from now on, and leaves the rest as it is" do
    text = { "path" => PATH, "fns" => [ { "fn" => "fallback", "value" => "someone" } ] }

    {
      sending("Hi ", { path: PATH }) => [ PATH ],
      sending({ path: "body.actor.login" }) => [],
      sending("Hi").tap { it["steps"][0]["fields"]["text"] << { "t" => "value", "value" => text } } => []
    }.each do |transform, paths|
      lose(@connection, PATH)
      @connection.update!(transform:)
      assert_equal paths, LostField.pluck(:path)
      LostField.delete_all
    end
  end

  test "a connection to another source loses nothing there" do
    lose(@connection, PATH)
    @connection.update!(source: sources(:shop))

    assert_empty LostField.all
  end

  test "what varies between the events of GitHub is no lost field, and one that GitHub renames is, for each kind that it sent 30 times" do
    paths = %w[ sender.login organization.login installation.id requested_reviewer.login requested_team.name pull_request.merged_by.login pull_request.milestone.title pull_request.body issue.pull_request.url head_commit.message comment.user.login ]
    each = { "t" => "each", "list" => { "path" => "body.commits", "fns" => [] }, "sep" => "", "parts" => [ { "t" => "value", "value" => { "path" => "author.username", "fns" => [] } } ] }
    @connection.update!(transform: sending(*paths.map { { path: "body.#{it}" } }).tap { it["steps"][0]["fields"]["text"] << each })

    run_stream(300)
    assert_empty LostField.all

    known = Event.group(:topic).having("count(*) >= 30").order(:topic).pluck(:topic)
    run_stream(60) { |payload, _| payload.except(:sender).merge(actor: payload[:sender]) }
    assert_equal [ [ PATH, known ] ], LostField.pluck(:path, :topics).map { |path, topics| [ path, topics.sort ] }
  end

  private
    # Events of one kind, as their deliveries leave them: + with the field, - without it, and a space where nothing looked for it.
    def receive(*marks, topic: "push", status: :delivered, path: PATH)
      marks.join.chars.map do |mark|
        travel 1.second
        event = @connection.source.events.create!(headers: {}, body: "{}", topic:)
        finish(event.deliveries.sole, mark, status, path:).tap { yield if block_given? }
      end
    end

    def finish(delivery, mark, status = :delivered, path: PATH)
      delivery.tap { it.update!(status:, fields_found: { "body.ref" => true, path => { "+" => true, "-" => false }[mark] }.compact) }
    end

    def run_stream(size, &)
      Event.where(id: stream_to(@connection.source, size, random: Random.new(1), &)).order(:id).each do |event|
        event.deliveries.create!(connection: @connection).update!(status: :delivered, fields_found: Transform.run_event(@connection.transform, event, "slack").found)
      end
    end
end
