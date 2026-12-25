require "test_helper"

class Wire::RefusalTest < ActiveSupport::TestCase
  setup { @github, @shop = sources(:github), sources(:shop) }

  test "each source has the requests that it refused and still keeps, the newest first" do
    travel_to(8.days.ago) { refuse @github }
    assert_empty Wire::Refusal.all

    refuse @shop
    3.times { refuse @github }
    @github.refused_requests.newest_first.second.update!(passes: true)

    assert_equal [ [ @github.refused_requests.maximum(:id), 3, 1 ], [ @shop.refused_requests.sole.id, 1, 0 ] ],
      Wire::Refusal.all.map { [ it.newest.id, it.count, it.passing ] }
    assert_equal [ @shop.refused_requests.sole, 1 ], Wire::Refusal.of(@shop).then { [ it.newest, it.count ] }
  end

  test "a request that is let in while the wire counts is not on it" do
    refuse @github
    let_in = ->(*, query) { RefusedRequest.delete_all if query[:sql].include?("FILTER") }

    ActiveSupport::Notifications.subscribed(let_in, "sql.active_record") { assert_empty Wire::Refusal.all }
  end

  test "a source that keeps no more of them says so" do
    stub_const(RefusedRequest, :KEPT, 2) do
      helpers = ApplicationController.helpers

      assert_equal [ 1, "2+", "2+" ], Array.new(3) { refuse(@github) && helpers.refused_count(Wire::Refusal.all.sole) }
    end
  end

  private
    def refuse(source)
      source.receive(Webhook.new(body: "hello"))
    end
end
