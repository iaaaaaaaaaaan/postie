require "test_helper"
require "test_helpers/delivery_test_helper"
require "test_helpers/lock_test_helper"

class LostFieldConcurrencyTest < ActiveSupport::TestCase
  include DeliveryTestHelper, LockTestHelper

  self.use_transactional_tests = false

  setup do
    Event.delete_all
    @connection = connect(sources(:github))
    @connection.update!(transform: sending({ path: "body.number" }))
    @deliveries = Array.new(40) { |n| finished(n < 36) }
  end

  teardown { [ Delivery, Event, Connection, Source ].each(&:delete_all) }

  test "of two deliveries that find the same lost field at the same moment, one keeps it" do
    looks = nil

    Connection.transaction do
      Connection.lock("FOR NO KEY UPDATE").find(@connection.id)
      looks = @deliveries.last(2).map { |delivery| Thread.new { LostField.learn_from(Delivery.find(delivery.id)) } }
      wait_until_blocked 2
    end

    looks.each(&:value)
    assert_equal "body.number", LostField.sole.path
  end

  test "a delivery that finds a lost field while a person saves a message without it keeps nothing" do
    look = nil

    Connection.transaction do
      Connection.find(@connection.id).update!(transform: sending("Hello"))
      look = Thread.new { LostField.learn_from(Delivery.find(@deliveries.last.id)) }
      wait_until_blocked 1
    end

    look.value
    assert_empty LostField.all
  end

  private
    # As its job leaves it, before anybody looks for lost fields.
    def finished(had)
      receive_event(sources(:github), { @connection => :delivered }, topic: "push").deliveries.sole.tap { it.update_columns(fields_found: { "body.number" => had }) }
    end
end
