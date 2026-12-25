require "test_helper"
require "test_helpers/endpoint_test_helper"

class Watches::PreviewsControllerTest < ActionDispatch::IntegrationTest
  include EndpointTestHelper

  setup do
    sign_in_as users(:one)
    @answer = { data: { deploys: [ { id: 2, title: "Deploy 2" }, { id: 1, title: "Deploy 1" } ] } }
    @site = start_endpoint { [ 200, {}, [ JSON.generate(@answer) ] ] }
  end

  test "a person sees what is there before they save" do
    assert_no_changes -> { [ Source.count, Watch.count, Event.count, Watch::Look.count ] } do
      post watches_preview_path, params: { watch: attributes(items_path: "data.deploys", sign_in: "bearer", token: "t0ken") }
    end

    assert_response :ok
    assert_select "turbo-frame#preview" do
      assert_select ".alert", /postie found 2 items.\s+When you save, postie only notes what is there at that moment. Each item that comes after that is an event./
      assert_equal [ "Deploy 2", "Deploy 1" ], css_select(".list-title").map(&:text)
      assert_select "code", /"id": 2,\s+"title": "Deploy 2"/
      assert_select "button", "Watch it"
    end
    assert_equal "Bearer t0ken", @site.requests.pop.headers["authorization"]
  end

  test "JSON asks where the items are, and a feed does not" do
    @answer = { message: "hello" }
    post watches_preview_path, params: { watch: attributes }
    assert_select ".alert", /postie cannot read this URL.\s+200 OK. The answer has no list at its top./
    assert_select "#watch_items_path"
    assert_select "button", "Watch it anyway"

    @answer = { version: "https://jsonfeed.org/version/1.1", items: [] }
    post watches_preview_path, params: { watch: attributes }
    assert_select ".alert", /postie found 0 items./
    assert_select "#watch_items_path", false
  end

  test "a list inside the answer is a find, which one press takes over" do
    post watches_preview_path, params: { watch: attributes }
    assert_select ".alert.tone-info", /postie found a list inside the answer.\s+Use data.deploys/
    assert_select "button[type=submit][name='watch[items_path]'][value='data.deploys'][formaction=?]", watches_preview_path, "Use data.deploys"
    assert_select "button", { text: /Watch it/, count: 0 }

    @answer[:builds] = [ { id: 1 } ]
    post watches_preview_path, params: { watch: attributes(items_path: "data.builds") }
    assert_select ".alert", /postie found lists inside the answer.\s+There is none at data.builds. Pick the one to watch.\s+Use data.deploys\s*Use builds/
    assert_select "button", "Watch it anyway"
  end

  test "a URL at the metadata service of a cloud is not read, and postie says why" do
    metadata_service do |service|
      post watches_preview_path, params: { watch: attributes(url: "#{service.url}/latest/meta-data/") }

      assert_select ".alert", /postie cannot read this URL.\s+postie sends no request to localhost, which is at 127.0.0.1, the metadata service of a cloud./
      assert_equal "", service.connection
    end
  end

  test "an entry that has the id of another one is not left out without a word" do
    @answer = { version: "https://jsonfeed.org/version/1.1", items: [ { id: "a", title: "One" }, { id: "b", title: "Two" }, { id: "a", title: "Three" } ] }
    post watches_preview_path, params: { watch: attributes }

    assert_select ".alert", /postie found 2 items.*1 entry has the id of another one, so postie leaves it out./m
  end

  test "fields that are not right make no request" do
    post watches_preview_path, params: { watch: attributes(url: "ftp://example.com") }

    assert_response :unprocessable_content
    assert_select ".alert", /postie did not look yet.\s+URL must start with https:\/\/ or http:\/\/./
    assert_select "button", { text: /Watch it/, count: 0 }
    assert_empty @site.requests
  end

  test "the preview of a change says what it makes events of, and saves nothing" do
    watch = Watch.for_new_source(**attributes(items_path: "data.deploys", sign_in: "bearer", token: "t0ken")).tap(&:save!)
    Watch.look_at(watch.id)
    unchanged = attributes(items_path: "data.deploys", sign_in: "bearer", token: "")

    preview_change watch, unchanged
    assert_select ".alert", /postie found 2 items.\s+It knows all of them already./
    assert_select "button", "Save"

    @answer[:data][:deploys].unshift({ id: 3 })
    preview_change watch, unchanged
    assert_select ".alert", /postie found 3 items.\s+1 of them is new, and an event with the next check./
    preview_change watch, unchanged.merge(url: "#{@site.url}/others")
    assert_select ".alert", /When you save, postie only notes what is there at that moment./
    assert_equal [ "Bearer t0ken" ], Array.new(@site.requests.size) { @site.requests.pop.headers["authorization"] }.uniq
    assert_equal [ @site.url, 2, 1 ], [ watch.reload.url, watch.seen_items.count, watch.looks.count ]
  end

  test "the saved secret does not go to another place for a preview either" do
    watch = Watch.for_new_source(**attributes(sign_in: "bearer", token: "t0ken")).tap(&:save!)
    other = start_endpoint

    preview_change watch, attributes(url: other.url, sign_in: "bearer", token: "")

    assert_response :unprocessable_content
    assert_select ".alert", /Token must be pasted again/
    watch.change(sign_in: "basic", user: "k3y", password: "x")
    preview_change watch, attributes(url: other.url, sign_in: "basic", user: "", password: "another")
    assert_select ".alert", /User must be pasted again/
    assert_empty other.requests
  end

  private
    def attributes(**changes)
      { name: "Releases", url: @site.url, every: "15", sign_in: "none" }.merge(changes)
    end

    def preview_change(watch, attributes)
      patch watch_preview_path(watch), params: { watch: attributes }
    end
end
