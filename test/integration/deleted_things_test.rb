require "test_helper"

class DeletedThingsTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:one)
    @source, @destination = sources(:github), Destination::Http.create!(name: "orders", url: "https://example.com/orders")
    @connection = Connection.create!(
      source: sources(:shop), destination: destinations(:deploys), transform: sending("Paid")
    )
  end

  test "every address of a deleted source, destination or connection leads to the log" do
    deleted = { "sources" => @source, "destinations" => @destination, "connections" => @connection }
    deleted.each_value(&:delete_later)

    deleted.each do |list, thing|
      addresses = addresses_of(list, thing)
      assert_operator addresses.size, :>, 2, list

      addresses.each do |verb, address|
        process verb, address
        assert_redirected_to changes_path(at: thing.change_place), "#{verb} #{address}"
      end
    end
  end

  test "the events of a deleted source cannot all be sent again" do
    @source.delete_later
    get new_resend_path(all: 1, source_id: @source)

    assert_redirected_to changes_path(at: @source.change_place)
  end

  private
    # Each route below the thing, with 1 for every other id. An open draft says it on its own page.
    def addresses_of(list, thing)
      routes = Rails.application.routes.routes.map do |route|
        path = route.path.spec.to_s.sub(":project_id", thing.project_id.to_s).delete_suffix("(.:format)")
        [ route.verb.downcase, path ]
      end
      below = routes.select { |_, path| path.match?(%r{\A/projects/\d+/#{list}/:\w+(/|\z)}) && path.exclude?("/draft") }

      below.map { |verb, path| [ verb, path.sub(/:\w+/, thing.id.to_s).gsub(/:\w+/, "1") ] }
    end
end
