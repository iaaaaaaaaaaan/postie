require "test_helper"

class Connection::HistoryTest < ActiveSupport::TestCase
  setup do
    Current.session = users(:one).sessions.create!
    @connection = Connection.create!(source: sources(:github), destination: destinations(:deploys), transform: sending("One"))
  end

  test "each save of another message is a version with the person who saved it, the first one included" do
    Current.session = users(:two).sessions.create!
    @connection.update!(transform: { mode: "javascript", code: "return { text: 'Two' }" })

    assert_equal [ [ users(:two), { "mode" => "javascript", "code" => "return { text: 'Two' }" } ], [ users(:one), sending("One") ] ], @connection.versions.map { [ it.user, it.transform ] }
  end

  test "a save of the same message is no version" do
    assert_no_difference -> { Connection::Version.count } do
      @connection.update!(source: sources(:shop))
      @connection.update!(transform: sending("One").to_a.reverse.to_h)
      @connection.update!(destination: Destination::Slack.create!(name: "alerts", webhook_url: "http://127.0.0.1:9/alerts"))
    end
  end

  test "a version knows the kind of destination that it was made for" do
    endpoint = Destination::Http.create!(name: "orders", url: "https://api.example.com/orders")
    @connection.update!(destination: endpoint, transform: Transform.starter("http"))

    assert_equal %w[ http slack ], @connection.versions.map(&:kind)
  end

  test "a save that fails is no version" do
    assert_no_difference(-> { Connection::Version.count }) { assert_not @connection.update(transform: { mode: "visual" }) }
  end

  test "a connection keeps its newest 20 versions, and no other loses any" do
    other = Connection.create!(source: sources(:github), destination: destinations(:deploys), transform: sending("Other"))
    25.times { |n| @connection.update!(transform: sending("Number #{n}")) }

    assert_equal 24.downto(5).map { sending("Number #{it}") }, @connection.versions.map(&:transform)
    assert_equal 1, other.versions.count
  end

  test "a version goes with its connection, and stays without its user" do
    users(:one).destroy!
    assert_nil @connection.versions.reload.sole.user

    assert_difference(-> { Connection::Version.count }, -1) { @connection.destroy! }
  end
end
