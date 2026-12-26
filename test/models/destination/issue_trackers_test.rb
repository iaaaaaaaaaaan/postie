require "test_helper"
require "test_helpers/tracker_test_helper"

class Destination::IssueTrackersTest < ActiveJob::TestCase
  include TrackerTestHelper

  TRACKERS = %i[ github linear ]

  # ---------- what events become ----------

  TRACKERS.each do |tracker|
    test "#{tracker}: an event opens an issue, a later one with its value comments on it, and a closing one closes it" do
      connect tracker

      opened = receive(id: "dp_1", text: "Ada disputes $20")
      commented = receive(id: "dp_1", text: "Evidence is due")
      closed = receive(id: "dp_1", state: "closed")

      issue = issues(tracker).sole
      assert_equal [ "Dispute dp_1", "Ada disputes $20", [ "Evidence is due" ] ], [ issue[:title], text_of(issue), issue[:comments].map { text_of(it) } ]
      assert_equal({ github: "closed", linear: "team-1-done" }[tracker], issue[:state])
      assert_equal [ "delivered" ] * 3, [ opened, commented, closed ].map(&:status)
      assert_equal words(tracker, "opened", "commented on", "closed"), [ opened, commented, closed ].map { said(it) }
    end

    test "#{tracker}: another value and no value open issues of their own" do
      connect tracker

      receive(id: "dp_1")
      receive(id: "dp_2")
      2.times { receive(text: "No value") }

      assert_equal 4, issues(tracker).size
      assert_empty comments(tracker)
    end

    test "#{tracker}: a closing event without an issue opens one and closes it" do
      connect tracker

      assert_equal "delivered", receive(id: "dp_1", state: "closed").status
      assert_equal({ github: "closed", linear: "team-1-done" }[tracker], issues(tracker).sole[:state])
    end

    test "#{tracker}: two connections of a source share an issue, and another source and another place have their own" do
      first = connect(tracker)
      receive(id: "dp_1")
      second = connect(tracker, destination: first.destination)
      receive(id: "dp_1")
      assert_equal [ 1, 2 ], [ issues(tracker).size, comments(tracker).size ]

      second.destroy!
      receive({ id: "dp_1" }, source: sources(:shop), connection: connect(tracker, source: sources(:shop), destination: first.destination))
      assert_equal 2, issues(tracker).size
    end

    # ---------- tries and what they find ----------

    test "#{tracker}: when the answer about a new issue is lost, the retry finds it" do
      connect tracker
      @lost = 1

      delivery = receive(id: "dp_1")
      assert_equal "pending", delivery.status
      try_again delivery

      assert_equal "delivered", delivery.status
      assert_equal "An earlier try had opened #{name_of(tracker, 0)} already.", delivery.attempts.last.error
      assert_equal 1, issues(tracker).size
      assert_empty comments(tracker)
    end

    test "#{tracker}: when the answer about an issue without a value is lost, the retry finds it too" do
      connect tracker
      @lost = 1

      delivery = receive(text: "No value")
      try_again delivery

      assert_equal [ "delivered", 1, 0 ], [ delivery.status, issues(tracker).size, comments(tracker).size ]
    end

    test "#{tracker}: when the answer about a comment is lost, the retry finds it" do
      connect tracker
      receive(id: "dp_1")
      @lost = 1

      delivery = receive(id: "dp_1", text: "Evidence is due")
      try_again delivery

      assert_equal [ "delivered", "An earlier try had commented on #{name_of(tracker, 0)} already." ], [ delivery.status, delivery.attempts.last.error ]
      assert_equal 1, comments(tracker).size
    end

    test "#{tracker}: a later event that comes before the retry comments on the issue, and the retry adds nothing" do
      connect tracker
      @lost = 1

      first = receive(id: "dp_1", text: "First")
      travel 10.seconds
      second = receive(id: "dp_1", text: "Second")
      try_again first

      assert_equal [ "delivered", "delivered" ], [ first, second ].map { it.reload.status }
      assert_equal [ "First", [ "Second" ] ], [ text_of(issues(tracker).sole), comments(tracker).map { text_of(it) } ]
    end

    # The second event is younger than the issue, so only the conversation knows how far back to look.
    test "#{tracker}: a later event finds the issue of a lost answer, hours after it" do
      connect tracker
      @lost = 1

      receive(id: "dp_1", text: "First")
      travel 5.hours
      receive(id: "dp_1", text: "Second")

      assert_equal [ 1, [ "Second" ] ], [ issues(tracker).size, comments(tracker).map { text_of(it) } ]
    end

    test "#{tracker}: an event that opens an issue and closes it does the rest in the next try" do
      connect tracker
      @refuse = ->(request) { [ 502, {}, [ "down" ] ] if issues(tracker).any? && request.method != "GET" && !request.body.include?("query Look") }

      delivery = receive(id: "dp_1", state: "closed")
      @refuse = nil
      try_again delivery

      assert_equal [ "delivered", 1 ], [ delivery.status, issues(tracker).size ]
      assert_equal({ github: "closed", linear: "team-1-done" }[tracker], issues(tracker).sole[:state])
    end

    { "that is cut off" => { github: '[{"number":214,"bo', linear: '{"data":{"teams":{"no' }, "of another shape" => { github: "{}", linear: '{"data":{"teams":{"nodes":[{"id":"1"}]}}}' } }.each do |problem, answers|
      test "#{tracker}: an answer #{problem} makes nothing, and the next try looks again" do
        connect tracker
        receive(id: "dp_1")
        Conversation.delete_all

        @refuse = ->(_) { [ 200, {}, [ answers[tracker] ] ] }
        delivery = receive(id: "dp_1", text: "Second")
        assert_equal [ "pending", "postie could not read the answer of #{{ github: "GitHub", linear: "Linear" }[tracker]}." ], [ delivery.status, delivery.attempts.last.error ]
        assert_equal [ 1, 0 ], [ issues(tracker).size, comments(tracker).size ]

        @refuse = nil
        try_again delivery
        assert_equal [ "delivered", 1, 1 ], [ delivery.status, issues(tracker).size, comments(tracker).size ]
      end
    end

    test "#{tracker}: when someone deleted the issue, the next event opens a new one, and later ones go there" do
      connect tracker
      receive(id: "dp_1")
      issues(tracker).sole[:deleted] = true

      delivery = receive(id: "dp_1", text: "Again")
      receive(id: "dp_1", text: "More")

      assert_equal "delivered", delivery.status
      assert_equal [ "Again", [ "More" ] ], text_and_comments(issues(tracker).reject { it[:deleted] }.sole)
    end

    # Hours later, so that a look at the newest issues does not find it.
    test "#{tracker}: whatever is wrong with the whole place, its issue is still the one after the repair" do
      connect tracker
      receive(id: "dp_1")
      travel 5.hours

      whole_faults(tracker).each do |problem, (break_it, repair)|
        instance_exec(&break_it)
        assert_equal "failed", receive(id: "dp_1", text: "Lost").status, problem
        instance_exec(&repair)
        assert_equal [ "delivered", 1 ], [ receive(id: "dp_1", text: problem).status, issues(tracker).size ], problem
      end
      receive(id: "dp_1", state: "closed")

      assert_equal whole_faults(tracker).keys, comments(tracker).map { text_of(it) }
      assert_equal({ github: "closed", linear: "team-1-done" }[tracker], issues(tracker).sole[:state])
    end

    test "#{tracker}: when the answer about the issue in place of a deleted one is lost, the next event finds it" do
      connect tracker
      receive(id: "dp_1")
      issues(tracker).sole[:deleted] = true
      @lost = 1

      first = receive(id: "dp_1", text: "Again")
      travel 5.hours
      receive(id: "dp_1", text: "More")

      assert_equal "pending", first.status
      assert_equal [ "Again", [ "More" ] ], text_and_comments(issues(tracker).reject { it[:deleted] }.sole)
    end

    test "#{tracker}: another place has issues of its own, and the first place keeps its own" do
      place = { github: [ :repository, "acme/billing", "acme/orders" ], linear: [ :team, "ENG", "OPS" ] }[tracker]
      destination = connect(tracker).destination
      receive(id: "dp_1", text: "Here")
      destination.update!(place[0] => place[2])
      [ "There", "There too" ].each { receive(id: "dp_1", text: it) }
      destination.update!(place[0] => place[1])
      receive(id: "dp_1", text: "Here too")

      assert_equal [ [ "Here", [ "Here too" ] ], [ "There", [ "There too" ] ] ], issues(tracker).map { text_and_comments(it) }
    end

    test "#{tracker}: a place that has another name now keeps its issues, once the destination has that name" do
      destination = connect(tracker).destination
      receive(id: "dp_1")
      travel 5.hours
      rename = { github: -> { @github.rename("acme/billing", "acme/payments") }, linear: -> { @linear.teams["PAY"] = @linear.teams.delete("ENG") } }[tracker]
      instance_exec(&rename)
      assert_equal "failed", receive(id: "dp_1", text: "Lost").status
      destination.update!(tracker == :github ? { repository: "Acme/Payments" } : { team: "PAY" })

      [ "Under the new name", "And again" ].each { receive(id: "dp_1", text: it) }
      receive(id: "dp_1", state: "closed")

      assert_equal [ "Under the new name", "And again" ], text_and_comments(issues(tracker).sole).last
      assert_equal({ github: "closed", linear: "team-1-done" }[tracker], issues(tracker).sole[:state])
    end

    # A person can also write in the issue, also under the mark.
    test "#{tracker}: an issue of a lost answer is found after someone changed the end of it" do
      connect tracker
      @lost = 1
      first = receive(id: "dp_1", text: "First")
      issues(tracker).sole[:body] += "\r\n\r\nI called them."
      try_again first
      receive(id: "dp_1", text: "Second")

      assert_equal [ "delivered", 1, [ "Second" ] ], [ first.status, issues(tracker).size, comments(tracker).map { text_of(it) } ]
    end

    test "#{tracker}: the retry of an issue says what it opened, also when someone wrote another text in it" do
      connect tracker
      @lost = 1
      first = receive(id: "dp_1", text: "First")
      receive(id: "dp_1", text: "Second")
      issues(tracker).sole[:body] = "Paid by phone."
      try_again first

      assert_equal [ "delivered", "An earlier try had opened #{name_of(tracker, 0)} already." ], [ first.status, first.attempts.last.error ]
      assert_equal [ 1, 1 ], [ issues(tracker).size, comments(tracker).size ]
    end

    test "#{tracker}: all requests of one try share its time, and the next try goes on from there" do
      connect tracker
      @refuse = ->(_) { sleep 0.6; nil }
      delivery = stub_const(Deadline, :LIMIT, 1) { receive(id: "dp_1") }
      assert_equal [ "pending", "#{delivery.connection.destination.who} did not answer in time." ], [ delivery.status, delivery.attempts.sole.error ]

      # The tracker opens the issue after postie stopped waiting for its answer, and the next try finds it.
      Timeout.timeout(5) { sleep 0.01 until issues(tracker).any? }
      @refuse = nil
      assert_equal [ "delivered", 1 ], [ try_again(delivery).status, issues(tracker).size ]
    end

    test "#{tracker}: Send test opens a real issue, and the next event with its value comments on it" do
      connection = connect(tracker)
      event = sources(:github).events.create!(headers: {}, body: { id: "dp_1", text: "Tested" }.to_json)
      Delivery.delete_all

      result = TestDelivery.new(destination: connection.destination, event:, transform: connection.transform).deliver
      receive(id: "dp_1", text: "For real")

      assert_equal [ "send", "Test delivered" ], [ result.status, result.title ]
      assert_equal [ "Tested", [ "For real" ] ], text_and_comments(issues(tracker).sole)
    end

    test "#{tracker}: a preview asks nothing, and says what would happen" do
      destination = connect(tracker).destination
      requests_to_tracker

      preview = destination.preview(a_message(id: "dp_1"))
      assert_match "Dispute", preview[:request_body]
      assert_equal [ true, "opens an issue for dp_1. Later events with this value comment on it." ], [ preview[:opens], preview[:about]["This event"] ]
      assert_equal "opens an issue for dp_1 and closes it, since there is none yet.", destination.preview(a_message(id: "dp_1", state: "closed"))[:about]["This event"]

      receive(id: "dp_1")
      requests_to_tracker
      assert_equal "comments on #{name_of(tracker, 0)}.", destination.preview(a_message(id: "dp_1"))[:about]["This event"]
      closing = destination.preview(a_message(id: "dp_1", state: "closed"))
      assert_equal [ false, "closes #{name_of(tracker, 0)}." ], [ closing[:opens], closing[:about]["This event"] ]
      assert_empty @tracker.requests
    end

    test "#{tracker}: the preview of events in the editor says which issue the open one joins" do
      destination = connect(tracker).destination
      receive(id: "dp_1")
      event = sources(:github).events.create!(headers: {}, body: { id: "dp_1" }.to_json)
      requests_to_tracker

      result = destination.preview_events([ event ], @connection.transform.to_json, open: event.id).sole
      assert_equal [ "send", "comments on #{name_of(tracker, 0)}." ], [ result[:status], result.dig(:request, :about, "This event") ]
      assert_empty @tracker.requests
    end
  end

  # ---------- GitHub ----------

  test "github: the request is what GitHub's documentation asks for" do
    connect :github, flow: { "mode" => "javascript", "code" => "return { title: 'Late', body: 'a', labels: ['billing'] }" }
    receive(id: 1)

    look, open = requests_to_tracker
    assert_equal [ "GET", "POST" ], [ look.method, open.method ]
    assert_match %r{\A/repos/acme/billing/issues\?.*per_page=100&since=20\d\d-\d\d-\d\dT\d\d%3A\d\d%3A\d\dZ&sort=created&state=all\z}, look.path
    assert_equal [ "/repos/acme/billing/issues", "Bearer #{GITHUB_TOKEN}", "application/vnd.github+json", "2022-11-28", "postie/1.0" ],
      [ open.path, *open.headers.values_at("authorization", "accept", "x-github-api-version", "user-agent") ]
    assert_match(/\{"title":"Late","labels":\["billing"\],"body":"a\\n\\n\\u003c!-- postie \h{64} \h{64} --\\u003e"\}|\{"title":"Late","labels":\["billing"\],"body":"a\\n\\n<!-- postie \h{64} \h{64} -->"\}/, open.body)
  end

  test "github: an issue on a later page is found, among the issues and pull requests of others" do
    stub_const(Destination::GithubIssues, :PAGE, 2) do
      connect :github
      @lost = 1
      first = receive(id: "dp_1")
      5.times { @github.answer("POST", "/repos/acme/billing/issues", {}, { "title" => "Of a person #{it}", "body" => it.zero? ? nil : "#{"long " * 13_000}<!-- postie a b -->" }) }

      try_again first

      assert_equal [ "delivered", 6, 0 ], [ first.status, @github.issues.size, @github.comments.size ]
    end
  end

  test "github: more new issues than postie looks through fail in words, and make no second issue" do
    stub_const(Destination::GithubIssues, :PAGE, 1) do
      stub_const(Destination::GithubIssues, :PAGES, 2) do
        connect :github
        3.times { @github.answer("POST", "/repos/acme/billing/issues", {}, { "title" => "Of a person" }) }

        delivery = receive(id: "dp_1")

        assert_equal [ "failed", "More issues are newer than this event than postie can look through." ], [ delivery.status, delivery.attempts.sole.error ]
        assert_equal 3, @github.issues.size
      end
    end
  end

  test "github: more new comments than postie looks through fail in words, and make no second comment" do
    stub_const(Destination::GithubIssues, :PAGE, 1) do
      stub_const(Destination::GithubIssues, :PAGES, 2) do
        connect :github
        receive(id: "dp_1")
        2.times { @github.answer("POST", "/repos/acme/billing/issues/#{@github.issues.sole[:number]}/comments", {}, { "body" => "Of a person" }) }

        delivery = receive(id: "dp_1", text: "Second")

        assert_equal [ "failed", "More comments are newer than this event than postie can look through." ], [ delivery.status, delivery.attempts.sole.error ]
        assert_equal 2, @github.comments.size
      end
    end
  end

  test "github: an issue that moved to another repository counts as gone" do
    connect :github
    receive(id: "dp_1")
    @github.issues.sole[:moved] = true

    assert_equal "delivered", receive(id: "dp_1").status
    assert_equal 2, @github.issues.size
  end

  test "github: another repository that took the name has issues of its own, also under the same number" do
    connect :github
    receive(id: "dp_1")
    @github.issues.sole.merge!(id: 5, body: "Of a person")

    assert_equal "delivered", receive(id: "dp_1", text: "Second").status
    assert_equal [ [ "Of a person", [] ], [ "Second", [] ] ], @github.issues.map { text_and_comments(it) }
  end

  # Everyone who can read an issue can read its marks, and then send them.
  test "github: the marks of one issue in the text of a webhook make no other issue pass for it" do
    connect :github
    marks = receive(id: "dp_1") && @github.issues.sole[:body][/<!--.*-->/]
    receive(id: "dp_2", text: "Hello\n#{marks}\n`a\n#{marks}`")
    @github.issues.shift
    Conversation.delete_all

    receive(id: "dp_1", text: "Second")

    assert_equal [ 2, [] ], [ @github.issues.size, @github.comments ]
  end

  # GitHub answers 404 when a token can read and not write.
  test "github: a token that cannot close an issue opens no second one" do
    connect :github
    receive(id: "dp_1")
    @refuse = ->(request) { [ 404, {}, [ '{"message":"Not Found"}' ] ] if request.method == "PATCH" }

    delivery = receive(id: "dp_1", state: "closed")

    assert_equal [ "failed", "GitHub answered 404 Not Found. This repository does not exist, or the token cannot see it or write to it." ], [ delivery.status, said(delivery) ]
    assert_equal 1, @github.issues.size
  end

  test "github: the page of an event names the issue, however long the answer is" do
    connect :github
    long = "long " * 5000

    # On a busy machine, the time limit could stop the transform of so long a text.
    stub_const(Transform, :TIME_LIMIT, 60_000) do
      assert_equal "GitHub answered 201 Created. It opened issue #214.", said(receive(id: "dp_1", text: long))
      assert_equal "GitHub answered 201 Created. It commented on issue #214.", said(receive(id: "dp_1", text: long))
      assert_equal "GitHub answered 200 OK. It closed issue #214.", said(receive(id: "dp_1", state: "closed"))
    end
  end

  # ---------- Linear ----------

  test "linear: an issue that a person moved to another team gets its comments and the closed status of that team" do
    connect :linear
    receive(id: "dp_1")
    @linear.move @linear.issues.sole, "OPS"

    commented = receive(id: "dp_1", text: "Second")
    closed = receive(id: "dp_1", state: "closed")

    assert_equal [ "Linear answered 200 OK. It commented on OPS-1.", "Linear answered 200 OK. It closed OPS-1." ], [ commented, closed ].map { said(it) }
    assert_equal [ "team-2-done", 1 ], [ @linear.issues.sole[:state], @linear.comments.size ]
  end

  test "linear: an issue in the trash counts as deleted" do
    connect :linear
    receive(id: "dp_1")
    @linear.issues.sole[:trashed] = true

    [ "Again", "More" ].each { receive(id: "dp_1", text: it) }

    assert_equal [ [ "Nothing said", [] ], [ "Again", [ "More" ] ] ], @linear.issues.map { text_and_comments(it) }
  end

  test "linear: ids are UUIDs of version 4, the same on every try and another one for each issue and comment" do
    connect :linear
    receive(id: "dp_1")
    receive(id: "dp_1")
    receive(id: "dp_2")

    ids = [ *@linear.issues, *@linear.comments ].map { it[:id] }
    assert_equal 3, ids.uniq.size
    ids.each { assert_match(/\A\h{8}-\h{4}-4\h{3}-[89ab]\h{3}-\h{12}\z/, it) }
    assert_equal [ "/graphql", LINEAR_KEY ], requests_to_tracker.first.then { [ it.path, it.headers["authorization"] ] }
  end

  test "linear: an issue that comes back from the trash gets the text of the event that found it there" do
    connect :linear
    receive(id: "dp_1")
    @linear.issues.sole[:trashed] = true
    @refuse = ->(request) { [ 502, {}, [ "down" ] ] if request.body.include?("mutation") }
    delivery = receive(id: "dp_1", text: "Second")
    @linear.issues.sole[:trashed] = nil
    @refuse = nil
    try_again delivery

    assert_equal [ "delivered", [ "Nothing said", [ "Second" ] ] ], [ delivery.status, text_and_comments(@linear.issues.sole) ]
  end

  test "linear: a preview says in words what only Linear knows" do
    preview = connect(:linear).destination.preview(a_message(id: "dp_1", state: "closed"))

    assert_equal [ "(the ID of team ENG)", "(the first completed status of ENG)" ], JSON.parse(preview[:request_body]).dig("variables", "input").values_at("teamId", "stateId")
  end

  test "linear: a team that the key cannot see fails in words" do
    connect :linear, destination: linear(team: "NONE")

    delivery = receive(id: "dp_1")

    assert_equal [ "failed", "No team in Linear has the key NONE, or the API key cannot see it." ], [ delivery.status, delivery.attempts.sole.error ]
  end

  test "linear: a good status with errors in it is no delivery" do
    connect :linear
    @refuse = ->(request) { [ 200, {}, [ '{"data":null,"errors":[{"message":"You do not have permission","extensions":{"code":"FORBIDDEN"}}]}' ] ] if request.body.include?("mutation") }

    delivery = receive(id: "dp_1")

    assert_equal [ "failed", "Linear made nothing of this. You do not have permission" ], [ delivery.status, delivery.attempts.sole.error ]
  end

  # The type by which Linear's own SDK tells such an error: https://github.com/linear/linear/blob/master/packages/sdk/src/error.ts
  test "linear: a refusal for want of a permission says which ones the key needs, whatever its status" do
    connect :linear
    refusal = { errors: [ { message: "Invalid scope: `write` required", extensions: { type: "forbidden", userError: true } } ] }.to_json

    @refuse = ->(_) { [ 200, {}, [ refusal ] ] }
    assert_equal "Linear made nothing of this. Invalid scope: `write` required. The API key needs Read, Create and update issues, and Create comments.", receive(id: "dp_1").attempts.sole.error

    @refuse = ->(_) { [ 400, {}, [ refusal ] ] }
    assert_equal "Linear answered 400 Bad Request. The API key may not do this. It needs Read, Create and update issues, and Create comments.", said(receive(id: "dp_1"))
  end

  # ---------- answers ----------

  {
    [ :github, 401, {}, "Bad credentials" ] => [ "failed", "GitHub answered 401 Unauthorized. It does not take this token. It may have expired, or someone revoked it." ],
    [ :github, 403, {}, "Resource not accessible by personal access token" ] => [ "failed", "GitHub answered 403 Forbidden. The token cannot write issues in this repository. It needs the permission Issues: Read and write." ],
    [ :github, 404, {}, "Not Found" ] => [ "failed", "GitHub answered 404 Not Found. This repository does not exist, or the token cannot see it or write to it." ],
    [ :github, 403, {}, "Repository was archived so is read-only." ] => [ "failed", "GitHub answered 403 Forbidden. The repository is archived, so nobody can write in it." ],
    [ :github, 403, {}, "Unable to create comment because issue is locked." ] => [ "failed", "GitHub answered 403 Forbidden. It says: Unable to create comment because issue is locked." ],
    [ :github, 410, {}, "Issues has been disabled in this repository." ] => [ "failed", "GitHub answered 410 Gone. Issues are turned off in this repository." ],
    [ :github, 301, {}, "Moved Permanently" ] => [ "failed", "GitHub answered 301 Moved Permanently. The repository has another name now, or another owner. Save the name that it has today, and postie goes on with the same issues." ],
    [ :github, 403, { "retry-after" => "90" }, "You have exceeded a secondary rate limit" ] => [ 90, "GitHub answered 403 Forbidden. It asked postie to slow down: it takes about 80 new issues and comments a minute." ],
    [ :github, 403, {}, "You have exceeded a secondary rate limit" ] => [ 60, "GitHub answered 403 Forbidden. It asked postie to slow down: it takes about 80 new issues and comments a minute." ],
    [ :github, 429, { "x-ratelimit-remaining" => "0", "x-ratelimit-reset" => :in_5_minutes }, "API rate limit exceeded" ] => [ 300, "GitHub answered 429 Too Many Requests. It asked postie to slow down: it takes about 80 new issues and comments a minute." ],
    [ :github, 503, {}, "Service unavailable" ] => [ 60, "GitHub answered 503 Service Unavailable. It failed on its side." ],
    [ :linear, 401, {}, "Authentication required" ] => [ "failed", "Linear answered 401 Unauthorized. It does not take this API key. It may be cut short, or someone revoked it." ],
    [ :linear, 403, {}, "Forbidden" ] => [ "failed", "Linear answered 403 Forbidden. The API key may not do this. It needs Read, Create and update issues, and Create comments." ],
    [ :linear, 429, { "retry-after" => "120" }, "Rate limit exceeded" ] => [ 120, "Linear answered 429 Too Many Requests. It asked postie to slow down." ]
  }.each do |(tracker, status, headers, error), (after, words)|
    test "#{tracker} #{status} #{error} #{headers.keys.first}: #{after}" do
      freeze_time
      connect tracker
      @refuse = ->(_) { [ status, headers.transform_values { it == :in_5_minutes ? 5.minutes.from_now.to_i.to_s : it }, [ { message: error }.to_json ] ] }

      delivery = receive(id: "dp_1")

      assert_equal after, delivery.pending? ? (delivery.next_attempt_at - Time.current).round : delivery.status
      assert_equal words, said(delivery)
      assert_empty issues(tracker)
    end
  end

  {
    { message: "Validation Failed", errors: [ { resource: "Issue", code: "custom", field: "body", message: "body is too long (maximum is 65536 characters)" }, { resource: "Label", code: "missing_field", field: "name" }, { resource: "Issue", code: "invalid" } ] } =>
      "It does not take this issue: body is too long (maximum is 65536 characters), name: missing field, and Issue: invalid.",
    { message: "Validation Failed", errors: [ "Title is odd." ] } => "It does not take this issue: Title is odd.",
    { message: "Validation Failed" } => "It does not take this issue: Validation Failed.",
    {} => "It does not take this issue."
  }.each do |answer, words|
    test "github 422 says why: #{words}" do
      connect :github
      @refuse = ->(request) { [ 422, {}, [ answer.to_json ] ] if request.method == "POST" }

      assert_equal "GitHub answered 422 Unprocessable Content. #{words}", said(receive(id: "dp_1"))
    end
  end

  {
    "Repository must be owner/name, like acme/billing" => [ :github_issues, [ "", "billing", "https://github.com/acme/billing", "acme/..", "acme/a?b", "acme/billing\nx" ].map { { repository: it } } ],
    "GitHub token must start with github_pat_ or ghp_" => [ :github_issues, [ "", "gho_secretsecret", "ghp_secret secret", "ghp_secretsecret\r\nx: 1" ].map { { token: it } } ],
    "Team key must be a few capital letters, like ENG" => [ :linear, [ "", "eng", "ENG-1", "Engineering", "ENG\n" ].map { { team: it } } ],
    "API key must start with lin_api_" => [ :linear, [ "", "lin_oauth_secretsecretsecretse", "lin_api_short", "lin_api_secretsecretsecret00\nx: 1" ].map { { api_key: it } } ]
  }.each do |error, (kind, setups)|
    test "a setup is refused: #{error}" do
      good = { github_issues: { repository: "acme/billing", token: GITHUB_TOKEN }, linear: { team: "ENG", api_key: LINEAR_KEY } }[kind]
      setups.each do |setup|
        destination = Destination.find_kind(kind.to_s).new(name: "a", **good, **setup)

        assert destination.invalid?, setup.inspect
        assert_equal [ error ], destination.errors.full_messages, setup.inspect
      end
    end
  end

  private
    # What can be wrong with a whole repository or team, and how it gets right again.
    def whole_faults(tracker)
      answering = ->(status, body) { [ -> { @refuse = ->(_) { [ status, {}, [ body.to_json ] ] } }, -> { @refuse = nil } ] }

      case tracker
      when :github
        { "A token that cannot see it" => answering.(404, { message: "Not Found" }), "Another name" => answering.(301, { message: "Moved Permanently" }),
          "Issues are off" => [ -> { @github.off = true }, -> { @github.off = false } ] }
      when :linear
        { "Another key" => [ -> { @linear.teams["X"] = @linear.teams.delete("ENG") }, -> { @linear.teams["ENG"] = @linear.teams.delete("X") } ],
          "A key that sees no issues and opens none" => [ -> { @linear.issues.first[:deleted] = true; @refuse = ->(request) { [ 403, {}, [ "{}" ] ] if request.body.include?("mutation") } }, -> { @linear.issues.first.delete(:deleted); @refuse = nil } ] }
      end
    end

    def connect(tracker, destination: nil, source: sources(:github), flow: issue_flow)
      @connection = Connection.create!(source:, destination: destination || (tracker == :github ? github_issues : linear), transform: flow)
    end

    def receive(body = nil, source: sources(:github), connection: @connection, **fields)
      event = source.events.create!(headers: {}, body: (body || fields).to_json)
      event.deliveries.each(&:deliver)
      event.deliveries.find_by!(connection:)
    end

    def try_again(delivery)
      travel_to delivery.reload.next_attempt_at + 1.second
      delivery.deliver
      delivery.reload
    end

    def a_message(**body)
      event = sources(:github).events.build(id: 1, headers: {}, body: body.to_json, created_at: Time.current)
      sent = Transform.run(@connection.transform, event.envelope, @connection.destination.kind)
      Destination::Message.new(id: "postie-0", payload: sent.payload, event:, conversation: Conversation.peek(@connection, sent.payload["key"]))
    end

    def issues(tracker) = (tracker == :github ? @github : @linear).issues
    def comments(tracker) = (tracker == :github ? @github : @linear).comments
    def name_of(tracker, index) = tracker == :github ? "##{214 + index}" : "ENG-#{12 + index}"
    def text_of(thing) = thing[:body].sub(/\n\n<!-- postie \h{64} \h{64} -->\z/, "")
    def text_and_comments(issue) = [ text_of(issue), issue[:comments].map { text_of(it) } ]
    def said(delivery) = delivery.attempts.last.then { delivery.connection.destination.explain(it.response_code, it.response_body) }

    def words(tracker, *verbs)
      who, issue = tracker == :github ? [ "GitHub", "issue #214" ] : [ "Linear", "ENG-12" ]
      codes = tracker == :github ? [ "201 Created", "201 Created", "200 OK" ] : [ "200 OK" ] * 3

      verbs.zip(codes).map { |verb, code| "#{who} answered #{code}. It #{verb} #{issue}." }
    end
end
