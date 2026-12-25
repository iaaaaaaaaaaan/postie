require "test_helper"
require "test_helpers/delivery_test_helper"

# Every time on every page goes through TimesHelper, so it is in the zone of the person who reads it.
class TimesOnPagesTest < ActionDispatch::IntegrationTest
  include DeliveryTestHelper

  # A clock, a date in digits, a day of a month, and the word that a page has only while postie does not know the zone.
  A_TIME = /\b\d{1,2}:\d{2}\b|\b\d{4}-\d{2}-\d{2}\b|\b\d{1,2} Dec\b|\bDec(ember)? \d{1,2}\b|\bUTC\b/
  # JSON, a file, what leads a signed-in person to another page, and the components with their made-up data.
  NO_PAGES = %w[ change_deletion connection_version source_events event_body events auth_oidc_callback auth_oidc_initiate auth_failure new_session components components_explorer ]

  test "only the helper finds the words for a time" do
    words = /\bUTC\b|strftime|time_tag|tag\.time|<time\b|to_formatted_s|to_fs(?!\(:delimited\))|\blocalize\b|I18n\.l\b|\btime_zone\b|\b(use|in_time|find)_zone\b/
    # The owner is an account that people share, and its mailbox has no zone.
    files = Dir["app/{controllers,form_builders,helpers,jobs,models,views}/**/*.{rb,erb}", base: Rails.root] - Dir["app/views/owner_mailer/*", base: Rails.root] - [ "app/helpers/times_helper.rb" ]

    assert_empty files.flat_map { |file| Rails.root.join(file).readlines.grep(words).map { "#{file}: #{it.strip}" } }
  end

  test "no page has a time that is in no zone, nor the word UTC, once postie knows the zone" do
    travel_to Time.utc(2026, 12, 19, 18, 45)
    sign_in_as users(:one)
    cookies["time_zone"] = "Asia/Seoul"
    pages = pages_with_times
    pages_in_routes = Rails.application.routes.routes.select { it.verb == "GET" && it.name && it.defaults[:controller] !~ %r{\A(scim|rails|turbo)/} }.map(&:name)

    assert_equal (pages_in_routes - NO_PAGES).sort, pages.keys.sort, "This test opens each page."
    pages.each { |name, paths| Array(paths).each { assert_times_in_seoul name, it } }

    [ { health: "down", failing_since: 1.day.ago }, { health: "throttled", next_turn_at: 1.day.from_now }, { health: "up", next_turn_at: Time.current } ].each do |state|
      Destination.update_all(state)
      pages.slice("root", "event", "connections", "edit_connection", "new_resend").each { |name, paths| Array(paths).each { assert_times_in_seoul "#{name} #{state}", it } }
    end
  end

  test "each part of a page that has a time says UTC while postie does not know the zone" do
    sign_in_as users(:one)

    pages_with_times.each do |name, paths|
      Array(paths).each do |path|
        get path
        clocks = Nokogiri::HTML5(response.body).css("time").select { it.text.match?(/\d:\d\d/) }
        clocks.each { |time| assert time.ancestors("dl, section, table, turbo-frame, .wire, main:has(.facts, .changes)").any? { it.text.include?("UTC") }, "#{name}: #{time.parent}" }
      end
    end
  end

  private
    def assert_times_in_seoul(name, path)
      get path
      assert_response :success, name

      page = Nokogiri::HTML5(response.body)
      page.css("time").each { assert_match(/Z .* KST\z/, "#{it["datetime"]} #{it["title"]}", name) }
      # What is data stays as it is: a body, a header, a transform, a value of a form. The name of a checkbox takes only text.
      page.css("time, code, pre, input[type=hidden], input[type=checkbox]").remove
      page.traverse { |node| assert_no_match A_TIME, node.text? ? node.text : node.values.join(" "), name if node.text? || node.element? }
    end

    def pages_with_times
      source, connection = sources(:github), connect(sources(:github), "#deploys")
      connection.update!(transform: sending("Another message"))
      event = receive_event(source, { connection => :failed }, request_method: "POST", stored_at: Time.current, answered_at: Time.current)
      receive_event(source, { connection => :retrying }, at: 2.days.ago)
      delivery = receive_event(source, { connection => :failed }).deliveries.sole
      delivery.cause.update!(since: 1.day.ago)
      Cause::Check.create!(cause: delivery.cause, user: users(:one), delivery:, error: "Slack answered 404.", ended_at: Time.current)
      event.deliveries.sole.update!(resent_at: Time.current, resent_by: users(:one))
      receive_event(source, { connection => :failed }, refused_at: 1.day.ago, request_method: "POST").deliveries.sole.update!(status: "dismissed", dismissed_at: Time.current, dismissed_by: users(:one))
      receive_event(source, request_method: "POST", pasted_by: users(:one))
      receive_event(source).update_columns(repeat_of_id: event.id, sent_anyway_at: Time.current)
      source.replace_token(keep: 1.day)
      source.retired_credentials.sole.destroy!
      source.replace_token(keep: 1.day)
      refused = source.receive(Webhook.new(body: "{")) && source.refused_requests.sole
      watch = Watch.create!(source: Source.new(name: "Releases"), url: "https://example.com/feed.xml", looked_at: Time.current, next_look_at: 1.hour.from_now)
      watch.looks.create!(status: 200, passed: true, note: "Nothing is new.")
      receive_event(watch.source)
      source.url_checks.create!(kind: "github", request_method: "POST", status: 200, passed: true, note: "It worked.")

      {
        "root" => [ root_path, root_path(choose: 1) ], "event" => Event.ids.map { event_path(it) }, "new_resend" => new_resend_path(event_ids: Event.ids),
        "connections" => connections_path, "new_connection" => new_connection_path, "edit_connection" => edit_connection_path(connection),
        "destinations" => destinations_path, "new_destination" => new_destination_path, "edit_destination" => edit_destination_path(connection.destination),
        "sources" => sources_path, "new_source" => new_source_path, "edit_source" => edit_source_path(source), "source" => [ source_path(source), source_path(watch.source) ],
        "source_refused_requests" => source_refused_requests_path(source), "source_refused_request" => source_refused_request_path(source, refused),
        "new_watch" => new_watch_path, "edit_watch" => edit_watch_path(watch),
        "changes" => changes_path, "users" => users_path, "new_user" => new_user_path, "edit_user_handles" => edit_user_handles_path(users(:one)), "account" => account_path,
        "new_password" => new_password_path, "edit_password" => edit_password_path(users(:one).password_reset_token)
      }
    end
end
