require "test_helper"
require "test_helpers/endpoint_test_helper"

class Watches::LooksControllerTest < ActionDispatch::IntegrationTest
  include EndpointTestHelper

  setup do
    sign_in_as users(:one)
    @status, @ids = 200, [ 1 ]
    @site = start_endpoint { [ @status, {}, [ JSON.generate(@ids.map { |id| { id: } }) ] ] }
    @watch = Watch.for_new_source(name: "Releases", url: @site.url).tap(&:save!)
  end

  test "create looks now, whenever the next look is due, and says what came of it" do
    post watch_look_path(@watch)
    assert_redirected_to source_path(@watch.source)
    assert_equal "Found 1 item. postie will send only new ones.", flash[:notice]

    @ids = [ 2, 1 ]
    post watch_look_path(@watch)
    assert_equal "1 new item became an event.", flash[:notice]

    @status = 404
    post watch_look_path(@watch)
    assert_equal "Nothing is at this URL. It moved or is gone.", flash[:alert]
  end

  test "a person sends the newest item again" do
    assert_difference(-> { @watch.source.events.count }) { post watch_newest_item_path(@watch) }
    assert_equal "Made an event of the newest item. It is event #{Event.last.id}.", flash[:notice]

    assert_no_difference -> { Event.count } do
      @ids = []
      post watch_newest_item_path(@watch)
      assert_equal "The URL lists no item yet.", flash[:alert]

      @status = 500
      post watch_newest_item_path(@watch)
      assert_equal "It failed on its side.", flash[:alert]
    end
  end
end
