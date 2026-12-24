require "test_helper"
require "test_helpers/lock_test_helper"

class CreateConcurrencyTest < ActionDispatch::IntegrationTest
  include LockTestHelper

  self.use_transactional_tests = false

  teardown { [ Session, Event, Destination, Source, Change ].each(&:delete_all) }

  test "two presses at the same moment make one connection" do
    connection = { source_id: sources(:shop).id, destination_id: destinations(:deploys).id, transform: sending("Paid").to_json }

    assert_equal [ [ root_path, "Created shop to deploys." ] ], twice_at_once(Connection, connections_path, connection:).uniq
    assert_equal 1, Connection.count
  end

  test "two presses at the same moment make one destination" do
    destination = { name: "alerts", webhook_url: "http://127.0.0.1:9/alerts" }

    answers = twice_at_once(Destination, destinations_path, destination:)

    assert_equal 1, Destination.where(name: "alerts").count
    alerts = Destination.find_by!(name: "alerts")
    assert_equal [ [ new_connection_path(destination_id: alerts), "Created alerts." ] ], answers.uniq
  end

  test "two presses at the same moment make one version of a message, and one line in the log" do
    connection = Connection.create!(source: sources(:shop), destination: destinations(:deploys), transform: sending("Paid"))

    answers = twice_at_once(Connection, connection_path(connection), verb: :patch, connection: { transform: sending("Refunded").to_json })

    assert_equal [ [ root_path, "Updated shop to deploys." ] ], answers.uniq
    assert_equal [ sending("Refunded"), sending("Paid") ], connection.versions.map(&:transform)
    assert_equal 1, Change.updated.count
  end

  private
    # Both have looked for what is there by the time that the first of them can write.
    def twice_at_once(model, path, verb: :post, **params)
      browsers = Array.new(2) { open_session.tap { |browser| browser.post session_path, params: { email_address: users(:one).email_address, password: "password" } } }
      requests = []

      model.transaction do
        model.lease_connection.execute "LOCK TABLE #{model.table_name} IN SHARE ROW EXCLUSIVE MODE"
        requests = browsers.map { |browser| Thread.new { browser.public_send(verb, path, params:) } }
        wait_until_blocked requests.size
      end

      requests.each(&:join)
      browsers.map { |browser| [ URI(browser.response.location).request_uri, browser.flash[:notice] ] }
    end
end
