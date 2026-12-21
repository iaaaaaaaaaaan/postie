require "test_helper"
require "test_helpers/endpoint_test_helper"
require "test_helpers/slack_test_helper"

class WatchTest < ActiveSupport::TestCase
  include ActionCable::TestHelper, ActiveJob::TestHelper, EndpointTestHelper, SlackTestHelper

  setup { @ids = [ 2, 1 ] }

  test "the first look only notes what is there, and then each new item is an event, oldest first" do
    watch = watching

    assert_no_difference -> { Event.count } do
      assert_equal [ 200, true, "Found 2 items. postie will send only new ones." ], look(watch)
    end

    @ids = [ 4, 3, 2, 1 ]
    assert_equal [ 200, true, "2 new items became events." ], look(watch)
    @ids = [ 4, 3, 1 ]
    assert_equal [ 200, true, "Nothing new." ], look(watch)
    assert_equal [ { "id" => 3, "title" => "Deploy 3" }, { "id" => 4, "title" => "Deploy 4" } ], watch.source.events.order(:id).map(&:payload)
  end

  test "a list that goes the other way gives its events in order too, and its newest item is the last" do
    @ids = [ 8, 9 ]
    watch = watching
    look watch

    @ids = [ 8, 9, 10, 11 ]
    look watch
    assert_equal [ 10, 11 ], watch.source.events.order(:id).map { it.payload["id"] }
    assert_equal 11, watch.send_newest.payload["id"]
  end

  test "an event of an item has no request, and goes through the connections" do
    slack = start_slack
    watch = watching
    connect watch.source, "#{slack.url}/services/deploys", transform: sending({ path: "body.title" })
    look watch
    @ids = [ 3, 2, 1 ]

    perform_enqueued_jobs { look watch }

    event = watch.source.events.sole
    assert_equal [ nil, nil, {}, "Deploy 3", nil ], [ event.request_method, event.query_string, event.headers, event.name, event.sender_id ]
    assert_equal [ "Deploy 3" ], texts_sent_to(slack)
  end

  test "after an empty first answer, the first item that comes is an event" do
    @ids = []
    watch = watching

    assert_equal [ 200, true, "Nothing is there yet. Each item that comes will be an event." ], look(watch)
    @ids = [ 1 ]
    assert_equal [ 200, true, "1 new item became an event." ], look(watch)
  end

  test "an item that went away and came back is no event" do
    watch = watching
    look watch
    @ids = []
    look watch
    @ids = [ 2, 1 ]

    assert_no_difference(-> { Event.count }) { look watch }
  end

  test "it remembers every item that is still listed, and the last ones that are not" do
    watch = watching
    look watch
    @ids = [ 5, 4, 3, 1 ]

    with_seen_items_kept(2) { look watch }

    assert_equal [ 1, 2, 3, 4, 5 ].map { Digest::SHA256.hexdigest(it.to_s) }.sort - keys_of(watch), []
    @ids = [ 8, 7, 6, 1 ]
    with_seen_items_kept(2) { look watch }
    assert_equal [ 1, 4, 5, 6, 7, 8 ].map { Digest::SHA256.hexdigest(it.to_s) }.sort, keys_of(watch)
  end

  test "an unchanged answer costs nothing but the question" do
    watch = watching
    look watch

    assert_equal [ 304, true, "Nothing changed since the last check." ], look(watch)
    assert_equal [ nil, '"2 1"' ], Array.new(2) { @site.requests.pop.headers["if-none-match"] }
  end

  test "an entry that is left out is in the words of each look" do
    site = start_endpoint { [ 200, {}, [ "<rss><channel>#{@ids.map { "<item><guid>#{it}</guid></item>" }.join}</channel></rss>" ] ] }
    watch = Watch.for_new_source(name: "Releases", url: site.url).tap(&:save!)
    @ids = %w[ b a b ]

    assert_equal [ 200, true, "Found 2 items. postie will send only new ones. 1 entry has the id of another one, so postie leaves it out." ], look(watch)
    @ids = %w[ c c b a ]
    assert_equal [ 200, true, "1 new item became an event. 1 entry has the id of another one, so postie leaves it out." ], look(watch)
  end

  test "open pages hear when the URL cannot be read any more, and when it can again" do
    watch = watching(id_path: "id")
    assert_no_broadcasts("wire") { look watch }

    [ [ nil ], [ 2, 1 ] ].each do |ids|
      @ids = ids
      assert_broadcasts("wire", 1) { look watch }
      assert_no_broadcasts("wire") { look watch }
    end
  end

  test "an answer that postie could not read does not count as seen" do
    watch = watching(id_path: "id")
    look watch
    @ids = [ 3, 2, nil ]
    assert_equal [ 200, false, "1 of 3 items have nothing in the field id, so postie cannot tell them apart. Give the path to a field that every item has." ], look(watch)

    assert_equal '"2 1"', watch.etag
    @ids = [ 3, 2, 1 ]
    assert_equal [ 200, true, "1 new item became an event." ], look(watch)
  end

  test "a look that breaks off halfway changes nothing, and the next one makes the event" do
    watch = watching
    look watch
    @ids = [ 4, 3, 2, 1 ]
    crash = ->(*, payload) { raise "postie stopped" if payload[:sql].start_with?("INSERT INTO \"events\"") }

    assert_raises(RuntimeError, match: "postie stopped") do
      ActiveSupport::Notifications.subscribed(crash, "sql.active_record") { Watch.look_at(watch.id) }
    end

    assert_equal [ 0, 2, 1 ], [ watch.source.events.count, watch.seen_items.count, watch.looks.count ]
    assert_equal [ 200, true, "2 new items became events." ], look(watch)
  end

  test "a failure is said in words, and the next look comes later each time" do
    @status = 500
    watch = watching

    freeze_time do
      waits = Array.new(8) { look(watch) && (watch.next_look_at - Time.current) / 60 }

      assert_equal [ 15, 30, 60, 120, 240, 360, 360, 360 ], waits.map(&:round)
      assert_equal [ 500, false, "The server has a problem of its own." ], look(watch)
      assert_nil watch.looked_at

      @status = 200
      look watch
      assert_equal [ 0, 15.minutes.from_now ], [ watch.failures, watch.next_look_at ]
    end
  end

  test "a URL that is looked at once a day is not looked at more often when it fails" do
    @status = 500
    watch = watching(every: 1440)

    freeze_time { look(watch) && assert_equal(1.day.from_now, watch.next_look_at) }
  end

  test "it waits as long as the other side asks" do
    @status, @headers = 429, { "retry-after" => "7200" }
    watch = watching

    freeze_time { look(watch) && assert_equal(2.hours.from_now, watch.next_look_at) }
  end

  test "it keeps the last 20 looks" do
    watch = watching
    21.times { look watch }

    assert_equal 20, watch.looks.count
    assert_equal "Nothing changed since the last check.", watch.looks.order(:id).first.note
  end

  test "another URL or another list starts over, and another sign-in does not" do
    watch = watching(items_path: nil)
    look watch

    { sign_in: "bearer", token: "t0ken" }.then { assert watch.change(it) }
    assert watch.looked_at
    assert_equal 2, watch.seen_items.count

    watch.update_columns(failures: 3, next_look_at: 1.day.from_now)
    assert watch.change(url: "#{@site.url}/others", token: "")
    assert_equal [ nil, nil, nil, 0, 0 ], [ watch.looked_at, watch.etag, watch.last_modified, watch.failures, watch.seen_items.count ]
    assert_operator watch.next_look_at, :<=, Time.current
    assert_equal [ 200, true, "Found 2 items. postie will send only new ones." ], look(watch)
  end

  test "another name changes nothing at the watch" do
    watch = watching
    look watch

    assert_no_changes(-> { watch.reload.next_look_at }) { assert watch.change(name: "Deploys") }
    assert_equal "Deploys", watch.source.reload.name
  end

  test "an item is an event, even with more [ in a string than a sender may send" do
    watch = watching
    look watch
    @ids, @title = [ 3, 2, 1 ], "[" * 1_000_001

    assert_equal [ 200, true, "1 new item became an event." ], look(watch)
    assert_equal @title, watch.source.events.sole.payload["title"]
    assert_equal @title, watch.send_newest.payload["title"]
  end

  test "the newest item is an event again when a person asks for it, and only then" do
    watch = watching
    look watch
    @ids = [ 3, 2, 1 ]

    assert_equal 3, watch.send_newest.payload["id"]
    assert_equal 3, watch.send_newest.payload["id"]
    assert_equal [ 200, true, "Nothing new." ], look(watch)

    @ids = []
    assert_nil watch.send_newest
  end

  test "sending the newest item forgets nothing that is still listed" do
    watch = watching
    look watch
    @ids = [ 5, 4, 3, 2, 1 ]

    with_seen_items_kept(1) { 2.times { watch.send_newest } }

    @ids = [ 5, 2, 1 ]
    assert_equal [ 200, true, "Nothing new." ], look(watch)
  end

  test "only a watch that is due has a job, and only one look at a time" do
    due = watching
    watching.update!(next_look_at: 1.minute.from_now)

    assert_enqueued_jobs(1, only: WatchJob) { Watch.look_at_due }
    assert_equal [ due.id ], enqueued_jobs.sole["arguments"]
  end

  test "a source has the kind of a watched URL if and only if it has a watch" do
    source = watching.source

    assert_not source.update(kind: "github")
    assert_not source.reload.update(signature_check: "github")
    assert_not sources(:github).update(kind: "watched")
    assert_predicate source.reload.sender, :present?
  end

  test "what a watch needs" do
    {
      { url: "ftp://example.com/" } => "URL must start with https:// or http://",
      { url: "https://" } => "URL must start with https:// or http://",
      { url: "https://example.com/a b" } => "URL must be a web address, with %20 for a space",
      { url: "https://ada:pass@example.com/" } => "URL must not have a user and a password. Pick how postie signs in instead",
      { every: 4 } => "Minutes between checks must be from 5 to 1440",
      { every: 1441 } => "Minutes between checks must be from 5 to 1440",
      { items_path: "a" * 201 } => "Path to the items is too long (maximum is 200 characters)",
      { items_path: "data[0]" } => "Path to the items must be names with dots between them, like data.deploys",
      { name: " " } => "Name can't be blank",
      { sign_in: "magic" } => "Sign in is not included in the list",
      { sign_in: "bearer" } => "Token can't be blank",
      { sign_in: "bearer", token: "a\nb" } => "Token must be one line",
      { sign_in: "basic", user: "a:b", password: "c" } => "User must be one line without a colon",
      { sign_in: "header", header_name: "Host", header_value: "a" } => "Header name is one that postie sets itself",
      { sign_in: "header", header_name: "x key", header_value: "a" } => "Header name must be letters, digits and dashes"
    }.each do |attributes, error|
      watch = Watch.for_new_source(name: "Releases", url: "https://example.com/feed", **attributes)

      assert_not watch.valid?, error
      assert_equal [ error ], watch.errors.full_messages
    end
  end

  test "a saved secret stays in the place that it was pasted for" do
    watch = watching(sign_in: "bearer", token: "t0ken")

    assert watch.change(url: "#{@site.url}/other", token: "")
    assert_not watch.change(url: "https://example.com/", token: "")
    assert_equal [ "Token must be pasted again, because postie gives the saved one to no other place" ], watch.errors.full_messages
    assert_not watch.reload.change(url: @site.url.sub("127.0.0.1", "localhost"), token: " ")
    assert watch.reload.change(url: "https://example.com/", token: "an0ther")
    assert_not watch.change(url: @site.url, sign_in: "header", header_name: "x-api-key")
  end

  test "a user is as secret as a password, because it can be a key" do
    watch = watching(sign_in: "basic", user: "k3y", password: "x")

    assert watch.change(url: "#{@site.url}/other", user: "", password: "")
    assert_equal [ "k3y", "x" ], [ watch.user, watch.password ]

    { { user: "", password: "another" } => "User", { user: "another", password: "" } => "Password" }.each do |pasted, missing|
      changed = Watch.find(watch.id)
      assert_not changed.change(url: "https://example.com/", **pasted)
      assert_equal [ "#{missing} must be pasted again, because postie gives the saved one to no other place" ], changed.errors.full_messages
    end
    assert Watch.find(watch.id).change(url: "https://example.com/", user: "another", password: "another")
  end

  test "a user can be as long as a key" do
    assert_predicate Watch.for_new_source(name: "Releases", url: "https://example.com/feed", sign_in: "basic", user: "k" * 4096, password: "x"), :valid?
  end

  test "the URL and the credentials are encrypted, and another sign-in drops the old ones" do
    watch = watching(sign_in: "bearer", token: "t0ken")
    row = -> { Watch.lease_connection.select_one("SELECT url, credentials FROM watches WHERE id = #{watch.id}").values.join }

    assert_no_match(/t0ken|127\.0\.0\.1/, row.call)
    watch.change(sign_in: "none")
    assert_empty watch.reload.credentials
  end

  private
    # A watch of a JSON list with an ETag, whose items are @ids.
    def watching(**attributes)
      @site ||= start_endpoint do |request|
        etag = "\"#{@ids.join(" ")}\""

        if @status.to_i >= 400
          [ @status, @headers || {}, [] ]
        elsif request.headers["if-none-match"] == etag
          [ 304, {}, [] ]
        else
          [ 200, { "etag" => etag }, [ JSON.generate(@ids.map { |id| { id:, title: @title || "Deploy #{id}" } }) ] ]
        end
      end

      Watch.for_new_source(name: "Releases", url: @site.url, **attributes).tap(&:save!)
    end

    # The status, the result and the words of a look.
    def look(watch)
      Watch.look_at(watch.id).then { |look| watch.reload && [ look.status, look.passed, look.note ] }
    end

    def keys_of(watch)
      watch.seen_items.pluck(:key).sort
    end

    def with_seen_items_kept(number)
      kept = Watch::SeenItem::KEPT
      Watch::SeenItem.send(:remove_const, :KEPT)
      Watch::SeenItem.const_set(:KEPT, number)
      yield
    ensure
      Watch::SeenItem.send(:remove_const, :KEPT)
      Watch::SeenItem.const_set(:KEPT, kept)
    end
end
