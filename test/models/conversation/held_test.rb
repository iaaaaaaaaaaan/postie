require "test_helper"
require "test_helpers/endpoint_test_helper"
require "test_helpers/queue_test_helper"

# The threads of messages that cannot go out as they come.
class Conversation::HeldTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper
  include EndpointTestHelper
  include QueueTestHelper

  setup do
    freeze_time
    @answers, @got, @taken = {}, [], 0
    @endpoint = start_endpoint do |request|
      message = JSON.parse(request.body)
      text = message["body"] || message["text"]
      @got << [ text, message.dig("m.relates_to", "event_id") || message.dig("reply_parameters", "message_id") ]
      status = @answers.fetch(text[/\A\w+/], @answers[:all]) || 200
      [ status, {}, [ ({ event_id: "$#{text}", result: { message_id: @taken += 1 } } if status == 200).to_json ] ]
    end
    destination = Destination::Matrix.create!(name: "deploys", homeserver: @endpoint.url, room_id: "!a:example.org", access_token: "token")
    @connection = Connection.create!(source: sources(:github), destination:, transform: { "mode" => "javascript", "code" => "return { text: body.text }", "thread" => "body.pr" })
  end

  test "after hours without an answer, each first message starts its thread, and what waited behind it joins, oldest first" do
    @answers[:all] = 503
    receive a: 45, b: 46, c: 45, d: 46, e: 45
    run_jobs_for 3.hours
    assert @connection.destination.reload.down?
    assert_equal [ nil ], @got.map(&:last).uniq

    @answers.clear
    @got.clear
    run_jobs_for 6.minutes

    assert_equal [ [ "a", nil ], [ "b", nil ], [ "c", "$a" ], [ "d", "$b" ], [ "e", "$a" ] ], @got
    assert_equal 5, Delivery.delivered.count
  end

  test "a first message that has to try again holds up no follow-up: the next one starts the thread, and the first joins it" do
    @answers["a"] = 503
    receive a: 45, b: 45
    run_due_jobs
    @answers.clear
    run_jobs_for 2.minutes

    assert_equal [ [ "a", nil ], [ "b", nil ], [ "a", "$b" ] ], @got
    assert_equal [ "$b" ], Conversation.pluck(:root)
  end

  test "so does one that the destination stumbles over once it is back" do
    @answers[:all] = 503
    receive a: 45, b: 45, c: 45
    run_due_jobs
    assert @connection.destination.reload.down?

    @answers = { "a" => 500 }
    @got.clear
    run_jobs_for 5.minutes + 10.seconds

    assert_equal [ [ "a", nil ], [ "b", nil ], [ "a", "$b" ], [ "c", "$b" ] ], @got
    assert @connection.destination.reload.up?
  end

  test "a bundle joins no thread and starts none, and the next message of each value goes on as before" do
    @connection.update!(bundle_over: 3)
    receive a: 45, b: 45, c: 45, d: 45, e: 46, f: 46
    run_jobs_for 2.minutes
    receive g: 45, h: 46, i: 46
    run_jobs_for 1.minute

    assert_equal [ [ "a", nil ], [ "b", "$a" ], [ "c", "$a" ], [ "3 events from github in 1 min:\n• d\n• e\n• f", nil ], [ "g", "$a" ], [ "h", nil ], [ "i", "$h" ] ], @got
  end

  test "a bundle of one event is that event's message, in its thread" do
    @connection.update!(bundle_over: 3)
    receive a: 45, b: 45, c: 45, d: 45
    run_jobs_for 2.minutes

    assert_equal [ "d", "$a" ], @got.last
  end

  test "what waits when its connection gets a destination of another kind starts a thread there" do
    receive a: 45
    run_due_jobs
    @answers[:all] = 503
    receive b: 45, c: 45, d: 45
    run_due_jobs
    assert @connection.destination.reload.down?

    @answers.clear
    @got.clear
    stub_const(Destination::Telegram, :API, @endpoint.url) do
      @connection.update!(destination: Destination::Telegram.create!(name: "on call", bot_token: "123456789:#{"a" * 35}", chat_id: "42"))
      run_jobs_for 10.seconds
    end

    assert_equal [ [ "b", nil ], [ "c", 2 ], [ "d", 2 ] ], @got
    assert_equal 4, Delivery.delivered.count
  end

  private
    def receive(messages)
      messages.each { |text, pr| @connection.source.events.create!(headers: {}, body: { pr:, text: }.to_json) }
    end
end
