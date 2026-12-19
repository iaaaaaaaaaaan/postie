require "test_helper"
require "test_helpers/endpoint_test_helper"

class ConversationTest < ActiveJob::TestCase
  include EndpointTestHelper

  setup do
    @taken = 100
    @endpoint = start_endpoint { [ 200, {}, [ { event_id: "$#{@taken += 1}:example.org" }.to_json ] ] }
    @connection = Connection.create!(source: sources(:github), destination: matrix, transform: sending("Build").merge("thread" => "body.pr"))
  end

  test "events with the same value go to one thread, and each other value gets a thread of its own" do
    receive({ pr: 45 }, { pr: 46 }, { pr: 45 }, { pr: "45" }, {})

    assert_equal [ nil, nil, "$101:example.org", "$101:example.org", nil ], threads
    assert_equal [ "$101:example.org", "$102:example.org" ], Conversation.order(:id).map(&:root)
    assert Delivery.all.all?(&:delivered?)
  end

  test "a first message that did not arrive starts no thread" do
    @endpoint.stop
    answers = [ [ 403, {}, [ "{}" ] ], [ 200, {}, [ '{"event_id":"$ok:example.org"}' ] ], [ 200, {}, [ '{"event_id":"$next:example.org"}' ] ] ]
    @endpoint = start_endpoint { answers.shift }
    @connection.destination.update!(homeserver: @endpoint.url, access_token: "secret_token")

    receive({ pr: 45 }, { pr: 45 }, { pr: 45 })

    assert_equal [ nil, nil, "$ok:example.org" ], threads
  end

  test "another room, another value and another connection start threads of their own" do
    receive({ pr: 45, branch: 45 })
    @connection.destination.update!(room_id: "!other:example.org")
    receive({ pr: 45, branch: 45 })
    @connection.update!(transform: sending("Build").merge("thread" => "body.branch"))
    receive({ pr: 45, branch: 45 })
    Connection.create!(source: sources(:github), destination: @connection.destination, transform: @connection.transform)
    receive({ pr: 45, branch: 45 })

    assert_equal 1, threads.compact.size
    assert_equal 4, Conversation.count
  end

  test "a new token keeps the threads" do
    receive({ pr: 45 })
    @connection.destination.update!(access_token: "another_token")
    receive({ pr: 45 })

    assert_equal [ nil, "$101:example.org" ], threads
  end

  test "a kind without threads keeps no conversation, and the message goes out" do
    @connection.update!(destination: Destination::Mattermost.create!(name: "town", webhook_url: "#{@endpoint.url}/hooks/a"))

    receive({ pr: 45 }, { pr: 45 })

    assert_equal 2, Delivery.where(status: "delivered").count
    assert_equal 0, Conversation.count
  end

  test "conversations go with their connection" do
    receive({ pr: 45 })
    @connection.destroy!

    assert_equal 0, Conversation.count
  end

  private
    def matrix
      Destination::Matrix.create!(name: "deploys", homeserver: @endpoint.url, room_id: "!a:example.org", access_token: "token")
    end

    def receive(*bodies)
      bodies.each do |body|
        perform_enqueued_jobs { sources(:github).events.create!(headers: {}, body: body.to_json) }
      end
    end

    # The event that each message answers, in the order that the messages came.
    def threads
      Array.new(@endpoint.requests.size) { JSON.parse(@endpoint.requests.pop.body).dig("m.relates_to", "event_id") }
    end
end
