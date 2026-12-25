require "test_helper"
require "test_helpers/delivery_test_helper"
require "test_helpers/endpoint_test_helper"

# A person reads each time in the zone that their browser says, and what is data is in UTC in every zone.
class TimeZoneTest < ActionDispatch::IntegrationTest
  include DeliveryTestHelper, EndpointTestHelper

  ZONES = [ "Asia/Seoul", "America/New_York", "Asia/Calcutta" ]

  setup do
    travel_as_owner_to Time.utc(2026, 12, 19, 18, 45)
    Event.delete_all
    @github = sources(:github)
  end

  {
    "Asia/Seoul" => [ "03:30:00", "00:00:00", "Dec 19", "23:59:59", "14:00:00", "13:59:59" ],
    "America/New_York" => [ "13:30:00", "10:00:00", "09:59:59", "00:00:00", "Dec 18", "23:59:59" ],
    "Asia/Calcutta" => [ "00:00:00", "Dec 19", "20:30:00", "20:29:59", "10:30:00", "10:29:59" ],
    nil => [ "18:30:00", "15:00:00", "14:59:59", "05:00:00", "04:59:59" ]
  }.each do |zone, expected|
    test "the wire has the times and the days of #{zone || "UTC, and says so, without a zone"}" do
      [ [ 4, 59, 59 ], [ 5 ], [ 14, 59, 59 ], [ 15 ], [ 18, 30 ] ].each { receive_event(@github, at: Time.utc(2026, 12, 19, *it)) }

      from(zone) { get root_path }

      assert_equal expected, css_select(".lines-day, .line-time").map(&:text)
      assert_equal (zone ? [] : [ "Times are UTC." ]), css_select(".wire-footer p").map(&:text)
    end
  end

  {
    "Asia/Seoul" => [ "Received", "2026-12-20 03:30:00", "Sunday, December 20, 2026 at 3:30:00 AM KST", "03:31", "18 Dec 21:00", "00:00 on December 27" ],
    "America/New_York" => [ "Received", "2026-12-19 13:30:00", "Saturday, December 19, 2026 at 1:30:00 PM EST", "13:31", "18 Dec 07:00", "10:00 on December 26" ],
    "Asia/Calcutta" => [ "Received", "2026-12-20 00:00:00", "Sunday, December 20, 2026 at 12:00:00 AM IST", "00:01", "18 Dec 17:30", "20:30 on December 26" ],
    nil => [ "Received (UTC)", "2026-12-19 18:30:00", "Saturday, December 19, 2026 at 6:30:00 PM UTC", "18:31 UTC", "18 Dec 12:00 UTC", "15:00 UTC on December 26" ]
  }.each do |zone, (label, received, full, today, earlier, works_until)|
    test "sentences and tables have the times of #{zone || "UTC, and say so, without a zone"}, and the full time on hover" do
      connection = connect(@github, "#deploys")
      event, = 2.times.map { receive_event(@github, { connection => :failed }, at: Time.utc(2026, 12, 19, 18, 30)) }
      event.deliveries.sole.update!(resent_at: Time.utc(2026, 12, 19, 18, 31), resent_by: users(:one))
      Delivery.order(:id).first.update!(created_at: Time.utc(2026, 12, 18, 12))
      @github.replace_token(keep: 7.days)
      RetiredCredential.last.update_columns(works_until: Time.utc(2026, 12, 26, 15))

      from zone do
        get root_path
        assert_select ".list-item", /They came from github since #{earlier}, the newest/
        assert_select ".list-item input[name=failed_until][value='2026-12-19T18:45:00.000000Z']"

        get event_path(event)
        assert_equal [ label, received ], css_select("dl > div").first.css("dt, dd").map(&:text)
        assert_equal [ full, "2026-12-19T18:30:00Z" ], css_select("dl time").first.then { [ it["title"], it["datetime"] ] }
        assert_select ".list-item", /sent it again at #{today}\./
        assert_equal zone.nil?, css_select(".panel-footer").text.include?("Times are UTC.")

        get source_path(@github)
        assert_select ".list-item", /The old URL works until #{works_until}\./

        RetiredCredential.last.destroy!
        get changes_path
        assert_select ".change-aspects", /works until #{works_until}/
      end
    end
  end

  test "a day of a zone with daylight saving can have 23 or 25 hours, and the time on hover tells two hours of one name apart" do
    travel_as_owner_to Time.utc(2027, 3, 15, 3, 59)
    [ [ 14, 4, 59, 59 ], [ 14, 5 ], [ 14, 6, 59, 59 ], [ 14, 7 ] ].each { receive_event(@github, at: Time.utc(2027, 3, *it)) }
    from("America/New_York") { get root_path }
    assert_equal [ "03:00:00", "01:59:59", "00:00:00", "Mar 13", "23:59:59" ], css_select(".lines-day, .line-time").map(&:text)

    Event.delete_all
    travel_as_owner_to Time.utc(2027, 11, 8, 4, 59)
    [ [ 7, 3, 59, 59 ], [ 7, 4 ], [ 7, 5, 30 ], [ 7, 6, 30 ] ].each { receive_event(@github, at: Time.utc(2027, 11, *it)) }
    from("America/New_York") { get root_path }
    assert_equal [ "01:30:00", "01:30:00", "00:00:00", "Nov 6", "23:59:59" ], css_select(".lines-day, .line-time").map(&:text)
    assert_equal [ "1:30:00 AM EST", "1:30:00 AM EDT" ], css_select(".line-time").first(2).map { it["title"][/\d+:.*/] }
  end

  test "the last day is the last 24 hours in every zone, also when the clocks change" do
    travel_as_owner_to Time.utc(2027, 3, 14, 16)
    last_day = [ [ 13, 15, 59 ], [ 13, 16 ], [ 13, 17 ] ].map { receive_event(@github, at: Time.utc(2027, 3, *it)) }.last(2)

    [ *ZONES, nil ].each do |zone|
      from(zone) { get root_path(range: "day") }
      assert_equal last_day.reverse.map { "line_event_#{it.id}" }, css_select(".line").map { it["id"] }, zone
    end
  end

  test "the older names that Chrome has for some zones are the same zones" do
    event = receive_event(@github)

    { "Asia/Calcutta" => "Asia/Kolkata", "Asia/Saigon" => "Asia/Ho_Chi_Minh", "Europe/Kiev" => "Europe/Kyiv", "America/Buenos_Aires" => "America/Argentina/Buenos_Aires" }.each do |names|
      older, newer = names.map { |name| from(name) { get event_path(event) } && css_select("dl time").first.to_h }
      assert_equal newer, older
      assert_not_includes older["title"], "UTC", "#{names.first} is no zone here."
    end
  end

  test "what is no name of a zone counts as none" do
    receive_event(@github)

    [ "", "Moon/Tranquility", "x" * 3000, "../../etc/passwd", "\xFF", "Asia/Seoul\0", "+09:00" ].each do |name|
      from(name) { get root_path }
      assert_select ".wire-footer p", "Times are UTC."
    end
  end

  # In March 2027, a day of New York has 23 hours, and at 18:30 UTC, it is the next day in Seoul already.
  test "what a person does stores and sends the same data in every zone" do
    received = []
    endpoint = start_endpoint { |request| received << request.body and [ 200, {}, [] ] }
    data = [ nil, *ZONES ].index_with do |zone|
      Delivery.delete_all
      [ Connection, Event, Change, Destination ].each(&:delete_all)
      received.clear

      from(zone) { data_of_a_week(endpoint) }.merge(received: received.dup)
    end

    assert_equal({
      listed: "2027-03-13T18:30:00.000Z", previewed: "2027-03-13T18:30:00.000Z", received: [ '{"at":"2027-03-13T18:30:00.000Z"}' ] * 2, stored: "2027-03-13",
      jobs: [ [ "UTC", "LineJob", "2027-03-13T18:30:00.000000000Z" ], [ "UTC", "MailDeliveryJob", "2027-03-13T18:30:00.000000000Z" ] ],
      gives_up_at: Time.utc(2027, 3, 16, 18, 30), works_until: Time.utc(2027, 3, 20, 18, 30), logged: "2027-03-20T18:30:00Z", session: "Sat, 20 Mar 2027 18:30:00 GMT", signed_in: true, repeats: true, kept: true
    }, data[nil])
    ZONES.each { assert_equal data[nil], data[it], it }
  end

  test "a link from a mail sets the password in every zone" do
    without_sso do
      ZONES.each do |zone|
        from(zone) { perform_enqueued_jobs { post passwords_path, params: { email_address: "two@example.com" } } }
        link = ActionMailer::Base.deliveries.last.text_part.decoded[%r{/passwords/\S+}]

        [ *ZONES, nil ].each do |other|
          from(other) { get link }
          assert_response :success, "asked for in #{zone}, and opened in #{other || "no zone"}"
        end
      end
    end
  end

  private
    def data_of_a_week(endpoint)
      travel_as_owner_to Time.utc(2027, 3, 13, 18, 30)
      transform = { mode: "javascript", code: "return { body: { at: event.received_at } }" }
      billing = Destination::Http.create!(name: "billing", url: endpoint.url)
      bucket = Destination::S3.create!(name: "archive", bucket_url: "https://storage.example.com/events", access_key_id: "AKIAEXAMPLE", secret_access_key: "a-secret")
      Connection.create!(source: @github, destination: billing, transform:)

      paste = -> { post source_pastes_path(@github), params: { paste: { text: %(curl #{hook_url(@github.reload.token)} -H 'X-GitHub-Event: push' -H 'X-GitHub-Delivery: 1' --json '{}') } } }
      paste.call
      event = Event.sole
      post hook_path(@github.token), params: +"{"
      get source_events_path(@github)
      listed = response.parsed_body["groups"].sole["events"].sole["event"]["received_at"]
      in_body, in_bucket = [ billing, bucket ].map do |destination|
        post destination_preview_path(destination), params: { transform: transform.to_json, event_id: event.id, event_ids: [ event.id ] }
        response.parsed_body["results"].sole
      end
      post destination_test_path(billing), params: { transform: transform.to_json, event_id: event.id }
      perform_enqueued_jobs only: DeliveryJob

      delivery = event.deliveries.sole
      delivery.update!(status: "failed", cause: Cause.behind(:setup, billing))
      post resends_path, params: { again: [ delivery.id ] }
      jobs = [ enqueued_jobs.last ]

      %w[ week none ].each { patch source_token_path(@github), params: { keep: it } }
      old_url = RetiredCredential.last
      delete source_retired_credential_path(@github, old_url)

      post session_path, params: { email_address: "one@example.com", password: "password" }
      jobs << enqueued_jobs.last
      session = response.headers["set-cookie"].to_s[/session_id=.*?expires=([^;]+)/, 1]

      travel_to Time.utc(2027, 3, 20, 18)
      paste.call
      get source_refused_requests_path(@github)
      kept = css_select("main a[href^='#{source_refused_requests_path(@github)}/']").any?
      get auth_oidc_initiate_path

      {
        listed:, previewed: in_body.dig("payload", "body", "at"), stored: in_bucket.dig("request", "request_line")[%r{/(\d{4}-.*?)/}, 1],
        jobs: jobs.map { [ it["timezone"], it["job_class"], it["arguments"].to_json[/"value":"(\d{4}-.*?)"/, 1] ] },
        gives_up_at: delivery.reload.give_up_at, works_until: old_url.works_until, logged: Change.last.aspects.sole.was.text,
        session:, signed_in: response.location == root_url, repeats: Event.last.repeat?, kept:
      }
    end

    # A session ends after a week.
    def travel_as_owner_to(time)
      travel_to time
      sign_in_as users(:one)
    end

    def from(zone)
      cookies.delete("time_zone")
      cookies["time_zone"] = zone if zone
      yield
    end
end
