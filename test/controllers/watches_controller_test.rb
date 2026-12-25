require "test_helper"
require "test_helpers/endpoint_test_helper"

class WatchesControllerTest < ActionDispatch::IntegrationTest
  include EndpointTestHelper

  setup do
    sign_in_as users(:one)
    @items = [ { id: 1, title: "Deploy 1" } ]
    @site = start_endpoint { [ 200, {}, [ JSON.generate(@items) ] ] }
  end

  test "new offers both ways in which events come, and no button to save yet" do
    get new_source_path
    assert_select "a[href=?]:not([aria-current])", new_watch_path, "Watch a URL"

    get new_watch_path
    assert_select "a[aria-current=page]", "Watch a URL"
    assert_select "nav.shell-nav [aria-current=page]", /Sources/
    assert_equal [ "See what is there" ], css_select("main form button").map { it.text.squish }
    assert_select "p.note:not([hidden])", "You can save after you have seen what is there."
    assert_equal [ "true" ] * 5, css_select("fieldset").map { it["disabled"] && "true" }
  end

  test "create makes a source, takes the first look and leads to it" do
    assert_difference -> { Source.count } => 1, -> { Event.count } => 0 do
      post watches_path, params: { watch: { name: "Releases", url: @site.url, every: "30", sign_in: "none" } }
    end

    source = Source.find_by!(name: "Releases")
    assert_equal [ "watched", 30 ], [ source.kind, source.watch.every ]
    assert_redirected_to source_path(source)
    follow_redirect!
    assert_select "[role=status]", /Created Releases/
    assert_select ".checks li", /Found 1 item. postie will send only new ones./
    assert_select "code", @site.url
    assert_select ".list-item", /postie checks it every 30 minutes, the last time just now and next in 30 min\./
    assert_no_match source.token, response.body
  end

  test "create and update lead to the wire that waits for a first event" do
    Event.delete_all

    post watches_path, params: { watch: { name: "Releases", url: @site.url, every: "30", sign_in: "none" } }
    assert_redirected_to root_path
    follow_redirect!
    assert_select ".beacon", /Watching for the first new item of Releases.*Found 1 item\. postie will send only new ones\./m

    patch watch_path(Watch.sole), params: { watch: { every: "15" } }
    assert_redirected_to root_path
  end

  test "create says what is wrong, next to each field" do
    assert_no_difference -> { Source.count } do
      post watches_path, params: { watch: { name: "Releases", url: "example.com", every: "1", sign_in: "bearer", token: "a b\nc" } }
    end

    assert_response :unprocessable_content
    assert_select "#watch_url_error", "URL must start with https:// or http://"
    assert_select "#watch_every_error", "Minutes between checks must be from 5 to 1440"
    assert_select "#watch_token_error", "Token must be one line"
    assert_select "#watch_token_hint", "Nothing was saved, so paste it again."
    assert_equal [ "watch_url" ], css_select("[autofocus]").map { it["id"] }
    assert_no_match(/a b/, response.body)
  end

  test "another place asks for the secret again, says why, and does not say that one is saved" do
    watch = watching(sign_in: "bearer", token: "t0ken-of-ada")

    patch watch_path(watch), params: { watch: { name: "Releases", url: "https://example.com/feed", every: "15", sign_in: "bearer", token: "" } }

    assert_response :unprocessable_content
    assert_select "#watch_token_error", "Token must be pasted again, because postie gives the saved one to no other place"
    assert_select "#watch_token[required][autofocus]:not([placeholder])"
  end

  test "a new secret that comes with a mistake elsewhere is not saved, and the form says so" do
    watch = watching(sign_in: "basic", user: "ada", password: "pass-of-ada")
    attributes = { url: @site.url, every: "15", sign_in: "basic", user: "" }

    patch watch_path(watch), params: { watch: { **attributes, name: "", password: "another" } }

    assert_select "#watch_name[autofocus]"
    assert_select "#watch_password[required]:not([placeholder]):not([value])"
    assert_select "#watch_password_hint", "Nothing was saved, so paste it again."
    assert_select "#watch_user[placeholder=?]:not([required])", "Saved. Paste to replace it."
    assert_select "#watch_user_hint", "Hidden like a password, because some services take a key here."
    assert_equal %w[ ada pass-of-ada ], Watch.find(watch.id).then { [ it.user, it.password ] }

    patch watch_path(watch), params: { watch: { **attributes, name: "Releases", password: "another" } }
    assert_redirected_to source_path(watch.source)
    assert_equal %w[ ada another ], Watch.find(watch.id).then { [ it.user, it.password ] }
  end

  test "edit shows what is saved, but not the secret" do
    watch = watching(sign_in: "header", header_name: "x-api-key", header_value: "k3y-of-ada", items_path: "data.deploys")

    get edit_source_path(watch.source)
    assert_redirected_to edit_watch_path(watch)
    follow_redirect!

    assert_equal [ @site.url, "x-api-key", nil, "data.deploys" ], %w[ url header_name header_value items_path ].map { css_select("#watch_#{it}").first["value"] }
    assert_select "#watch_header_value[placeholder=?]:not([required])", "Saved. Paste to replace it."
    assert_select "button", "Save"
    get source_path(watch.source)
    assert_select "code", /x-api-key: ••••••••/
    assert_no_match(/k3y-of-ada/, response.body)
  end

  test "edit says that a user and a password are saved, and shows neither" do
    watch = watching(sign_in: "basic", user: "k3y-of-ada", password: "pass-of-ada")

    get edit_watch_path(watch)
    %w[ user password ].each { assert_select "#watch_#{it}[type=password][placeholder=?]:not([required]):not([value])", "Saved. Paste to replace it." }
    patch watch_path(watch), params: { watch: { name: "", url: @site.url, every: "15", sign_in: "basic", user: "k3y-of-bob", password: "" } }
    assert_select "#watch_name_error"
    assert_no_match(/k3y-of|pass-of/, response.body)

    get source_path(watch.source)
    assert_select "code", /authorization: Basic ••••••••$/
    assert_no_match(/k3y-of|pass-of|#{[ "k3y-of-ada:pass-of-ada" ].pack("m0")}/, response.body)
  end

  test "update changes the watch and looks at once" do
    watch = watching

    patch watch_path(watch), params: { watch: { name: "Deploys", url: "#{@site.url}/deploys", every: "15", sign_in: "none" } }

    assert_redirected_to source_path(watch.source)
    assert_equal [ "Deploys", "#{@site.url}/deploys", 1 ], [ watch.source.reload.name, watch.reload.url, watch.looks.count ]

    assert_no_difference(-> { watch.looks.count }) do
      patch watch_path(watch), params: { watch: { name: "Releases", url: "#{@site.url}/deploys", every: "15", sign_in: "none" } }
    end
  end

  test "update says what is wrong and changes nothing" do
    watch = watching

    patch watch_path(watch), params: { watch: { name: "", url: "nowhere", every: "15", sign_in: "none" } }

    assert_response :unprocessable_content
    assert_select "#watch_name_error", "Name can't be blank"
    assert_equal [ "Releases", @site.url ], [ watch.source.reload.name, watch.reload.url ]
  end

  test "the page of a source that cannot be read says why" do
    @site.stop
    watch = watching
    Watch.look_at(watch.id)

    get source_path(watch.source)
    assert_select ".list-item", /Watched URL\s+Cannot read it.*postie could not connect to the server\./m
    assert_select ".checks li", /No answer/
    assert_select ".page-header .button-primary", "Edit"
    assert_equal 1, response.body.scan("postie could not connect to the server.").size
    get sources_path
    assert_select ".list-item", /Releases\s+Watched URL\s+Cannot read it/
  end

  test "the page says how long postie waits after a failure, and how often it checks once it works" do
    @site.stop
    watch = watching

    Watch.look_at(watch.id)
    get source_path(watch.source)
    assert_select ".list-item .note", "postie checks it every 15 minutes, the last time just now and next in 15 min."

    Watch.look_at(watch.id)
    get source_path(watch.source)
    assert_select ".list-item .note", "postie checks it every 15 minutes while it works, the last time just now and next in 30 min."
  end

  test "the page of an event of an item says where it comes from, without headers" do
    watch = watching
    event = watch.send_newest

    get event_path(event)

    assert_select "p", /postie found it at the URL that it watches/
    assert_select "h2", text: "Headers", count: 0
  end

  test "a watched source takes no sample of a webhook" do
    watch = watching

    assert_no_difference(-> { Event.count }) { post source_samples_path(watch.source) }
    assert_response :bad_request
  end

  private
    def watching(**attributes)
      Watch.for_new_source(name: "Releases", url: @site.url, **attributes).tap(&:save!)
    end
end
