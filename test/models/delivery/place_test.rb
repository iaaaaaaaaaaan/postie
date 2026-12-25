require "test_helper"
require "test_helpers/delivery_test_helper"
require "test_helpers/endpoint_test_helper"
require "test_helpers/queue_test_helper"

class Delivery::PlaceTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper
  include DeliveryTestHelper
  include EndpointTestHelper
  include QueueTestHelper

  setup do
    freeze_time
    @answers = { "/old" => 200, "/new" => 200 }
    @endpoint = start_endpoint { |request| [ @answers.fetch(request.path), {}, [] ] }
    @old, @new = %w[ old new ].map { Destination::Http.create!(name: it, url: "#{@endpoint.url}/#{it}") }
    @connection = Connection.create!(source: sources(:github), destination: @old, transform: Transform.starter("http"))
  end

  test "one that ended keeps where it went once its connection leads elsewhere, by the name of today" do
    delivered = receive
    @connection.update!(transform: code("return null"))
    skipped = receive
    @connection.update!(transform: code("throw new Error('No text')"))
    failed = receive
    dismissed = receive.tap { Delivery.where(id: it).dismiss(by: users(:one)) }
    ended = [ delivered, skipped, failed, dismissed ]
    @connection.update!(destination: @new, transform: Transform.starter("http"))
    @old.update!(name: "older")

    assert_equal [ [ "delivered", "older", true ], [ "skipped", "older", true ], [ "failed", "older", true ], [ "dismissed", "older", true ] ],
      ended.map(&:reload).map { [ it.status, it.place.name, it.moved? ] }
    assert_equal [ "new", false ], receive.then { [ it.place.name, it.moved? ] }

    @connection.update!(destination: @old)
    assert_equal [ [ "older", false ] ], ended.map(&:reload).map { [ it.place.name, it.moved? ] }.uniq, "it leads there again"
  end

  test "one whose place is deleted since keeps its name and its kind, and goes only with its connection" do
    slack = Destination::Slack.create!(name: "#ops", webhook_url: "#{@endpoint.url}/old")
    @connection.update!(destination: slack, transform: sending("Hello"))
    delivery = receive
    @connection.update!(destination: @new, transform: Transform.starter("http"))
    slack.update!(name: "#operations")
    slack.destroy!

    assert_equal [ "#operations", "Slack answered 200 OK.", true ], delivery.reload.then { [ it.place.name, it.place.explain(200), it.moved? ] }
    Change.delete_all
    assert_equal "A deleted destination", Delivery.find(delivery.id).place.name

    @connection.destroy!
    assert_empty Delivery.all
  end

  test "one that waits goes along with its connection, and each try keeps where it went" do
    @answers["/old"] = 503
    delivery = receive
    assert_equal [ :retrying, [ delivery ], @old ], [ delivery.state, Delivery.retrying.to_a, delivery.place ]

    @connection.update!(destination: @new)
    assert_equal [ :queued, [], @new ], [ delivery.reload.state, Delivery.retrying.to_a, delivery.place ], "the new place did not answer yet"
    assert_equal [ @old ], places_of_tries(delivery)

    @answers["/new"] = 503
    run_due_jobs
    assert_equal [ :retrying, [ delivery ], [ @old, @new ] ], [ delivery.reload.state, Delivery.retrying.to_a, places_of_tries(delivery) ]

    @answers["/new"] = 200
    run_jobs_for 5.minutes
    assert_equal [ "delivered", @new, [ @old, @new, @new ] ], [ delivery.reload.status, delivery.place, places_of_tries(delivery) ]
    assert_equal %w[ /old /new /new ], paths
  end

  test "one that waited for the old place and that the connection skips after the move ended at the new one" do
    @connection.pause
    delivery = receive
    @connection.update!(destination: @new, transform: code("return null"))
    @connection.resume
    run_due_jobs

    assert_equal [ "skipped", @new, false ], delivery.reload.then { [ it.status, it.place, it.moved? ] }
  end

  test "what a person sends again goes where the connection leads by then, and what arrived before stays where it is" do
    arrived = receive
    @answers["/old"] = 404
    failed = receive
    @connection.update!(destination: @new)

    Delivery.where(id: failed).send_again(by: users(:one))
    Delivery.where(id: arrived).send_second_time(by: users(:one))
    assert_equal [ [ @new, true ], [ @new, false ], [ @old, true ] ], [ failed, arrived.resend, arrived ].map { [ it.reload.place, it.moved? ] }

    run_due_jobs
    assert_equal [ [ @new, [ @old, @new ] ], [ @new, [ @new ] ], [ @old, [ @old ] ] ], [ failed, arrived.resend, arrived ].map { [ it.reload.place, places_of_tries(it) ] }
    assert_equal %w[ /old /old /new /new ], paths
  end

  test "a check that the new place refuses says where it went, and changes nothing else of its delivery" do
    @answers["/old"] = 404
    delivery = receive
    @connection.update!(destination: @new)
    before = delivery.reload.attributes

    @answers["/new"] = 403
    travel 1.minute
    Cause.unsettled.sole.check(by: users(:one))
    run_due_jobs

    assert_equal [ @new, [ @old, @new ] ], [ delivery.reload.place, places_of_tries(delivery) ]
    assert_equal before.except("destination_id"), delivery.attributes.except("destination_id")
  end

  private
    def receive
      sources(:github).events.create!(headers: {}, body: "{}").deliveries.sole.tap { run_due_jobs }.reload
    end

    def places_of_tries(delivery) = delivery.attempts.reload.map(&:destination)
    def paths = Array.new(@endpoint.requests.size) { @endpoint.requests.pop.path }
    def code(source) = { "mode" => "javascript", "code" => source }
end
