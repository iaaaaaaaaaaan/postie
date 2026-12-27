require "test_helper"
require "test_helpers/delivery_test_helper"

class LostFieldsControllerTest < ActionDispatch::IntegrationTest
  include DeliveryTestHelper

  test "the page of a connection says which field its message misses, until a person closes the ones that they saw" do
    connection = connect(sources(:github))
    lost, other = lose(connection, "body.sender.login"), lose(connection, "body.ref", since: 1.day.ago)
    sign_in_as users(:one)

    get edit_connection_path(connection)
    assert_select "#lost-fields .tone-warning", /2 fields are missing from the events of github\s*For about 3 hours, push events have come without sender\.login\. For 1 day, push events have come without ref\./
    assert_select "#lost-fields button", "Got it"

    delete lost_fields_path(ids: [ lost.id ]), as: :turbo_stream
    assert_select "turbo-stream[action=remove][target=lost-fields]"
    assert_equal [ true, false ], [ lost, other ].map { it.reload.closed_at? }
    get edit_connection_path(connection)
    assert_equal [ "ref" ], css_select("#lost-fields code").map(&:text)
  end
end
