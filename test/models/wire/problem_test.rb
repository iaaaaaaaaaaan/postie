require "test_helper"
require "test_helpers/delivery_test_helper"

class Wire::ProblemTest < ActiveSupport::TestCase
  include DeliveryTestHelper

  test "a problem knows how many of its failures the server stopped for want of memory" do
    connection = connect(sources(:github))
    [ Transform::OUT_OF_MEMORY, "No deploy here.", Transform::OUT_OF_MEMORY ].each do |error|
      receive_event(sources(:github), { connection => :queued }).deliveries.sole.then { find_cause(it.tap { it.update!(status: :failed, last_error: error) }) }
    end

    assert_equal [ 3, 2 ], Wire::Problem.all.sole.then { [ it.failed, it.out_of_memory ] }
  end
end
