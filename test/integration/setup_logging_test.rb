require "test_helper"

# A new kind of destination and a new field are in this test by themselves.
class SetupLoggingTest < ActionDispatch::IntegrationTest
  test "postie's own log has nothing that a person types for a destination, but its name" do
    sign_in_as users(:one)

    Destination.kinds.each do |kind|
      typed = kind.fields.to_h { [ it.name, "https://example.com/canary" ] }
      log = capture_log do
        post destinations_path(kind: kind.kind), params: { destination: { name: "the name", **typed } }
        patch destination_path(destinations(:deploys)), params: { destination: { name: "", **typed } }
      end

      assert_match(/Parameters: .*"name" => "the name"/, log)
      assert_no_match(/canary/, log, kind)
    end
  end
end
