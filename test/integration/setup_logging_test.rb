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

  test "postie's own log has nothing that a person types for a watched URL, but its name" do
    sign_in_as users(:one)
    typed = { url: "http://127.0.0.1:1/canary", items_path: "canary", id_path: "canary", **Watch::SignIn::FIELDS.values.flatten.index_with("canary") }

    Watch::SignIn::KINDS.each_key do |sign_in|
      log = capture_log do
        post watches_path, params: { watch: { name: "the name", every: "15", sign_in:, **typed } }
        patch watch_path(Watch.last), params: { watch: { name: "", every: "canary", sign_in:, **typed } }
      end

      assert_match(/Parameters: .*"name" => "the name"/, log)
      assert_no_match(/canary/, log, sign_in)
    end
  end
end
