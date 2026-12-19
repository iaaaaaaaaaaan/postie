require "test_helper"
require "test_helpers/agent_test_helper"
require "test_helpers/queue_test_helper"

class SubscriptionTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper
  include AgentTestHelper
  include QueueTestHelper

  setup do
    freeze_time
    @answer, @got = [ 204, {}, [] ], []
    @endpoint = start_agent_endpoint do |request|
      body = JSON.parse(request.body)
      @got << (body["data"] ? body["data"]["n"] : body["type"])
      @answer
    end
    @url, @agent = "#{@endpoint.url}/events", create_agent
  end

  test "what comes before the approval waits, and then goes out oldest first, next to what came in between" do
    subscription = subscription_of(@agent, @url, approved: false, ends_at: nil)
    3.times { receive n: it }
    run_jobs_for 4.days

    assert_empty @got
    assert_equal :approval, subscription.connection.hold
    assert_equal 3, subscription.deliveries.pending.count, "postie gives up on nothing that waits for a person"

    receive n: 3
    assert_equal 4, subscription.approve(users(:one))
    run_jobs_for 1.minute

    assert_equal [ 0, 1, 2, 3 ], @got
    assert_equal 4, subscription.deliveries.delivered.count
    assert_equal [ true, users(:one), Time.current - 1.minute ], subscription.reload.then { [ it.approved?, it.decided_by, it.decided_at ] }
    assert_not subscription.approve(users(:two)), "it is decided"
  end

  test "a person who pauses the connection holds it also after the approval" do
    subscription = subscription_of(@agent, @url, approved: false)
    subscription.connection.pause
    receive n: 1
    subscription.approve(users(:one))
    run_jobs_for 1.minute
    assert_empty @got

    subscription.connection.reload.resume
    run_jobs_for 1.minute
    assert_equal [ 1 ], @got
  end

  test "a refusal skips what waits, says who refused, takes no new event and tells the agent" do
    subscription = subscription_of(@agent, @url, approved: false)
    receive n: 1

    assert subscription.refuse(users(:one))
    receive n: 2
    run_jobs_for 1.day

    assert_equal [ "terminated" ], @got
    assert_equal [ [ "skipped", "one@example.com refused this subscription of Release bot." ] ], subscription.deliveries.pluck(:status, :last_error)
    assert_not subscription.approve(users(:one))
    assert_not subscription.refuse(users(:one))
  end

  test "the word that a person refused is signed, and comes again until the agent has it" do
    subscription = subscription_of(@agent, @url)
    @answer = [ 503, {}, [] ]
    subscription.refuse(users(:one))
    run_jobs_for 1.minute
    @answer = [ 204, {}, [] ]
    run_jobs_for 1.hour

    first, *, last = Array.new(@endpoint.requests.size) { @endpoint.requests.pop }
    assert signed?(last, SECRET)
    assert_match(/\Amsg_terminated_\h{64}\z/, last.headers["webhook-id"])
    assert_equal [ first.headers["webhook-id"], subscription.uid ], last.headers.values_at("webhook-id", "x-mcp-subscription-id")
    assert_equal({ "type" => "terminated", "error" => { "code" => -32024, "message" => "Forbidden", "data" => { "reason" => "A person refused this subscription in postie." } } }, JSON.parse(last.body))
    assert_empty enqueued_jobs
  end

  test "an approved one that ends stops at once, also between two tries, and keeps what went to it" do
    subscription = subscription_of(@agent, @url)
    receive n: 1
    run_due_jobs
    @answer = [ 503, {}, [] ]
    receive n: 2
    run_due_jobs
    assert_equal [ 1, 2 ], @got

    subscription.unsubscribe
    receive n: 3
    run_jobs_for 1.day

    assert_equal [ 1, 2 ], @got
    assert_equal [ [ "delivered", nil ], [ "skipped", "The subscription of Release bot ended before this event went out." ] ], subscription.deliveries.order(:id).pluck(:status, :last_error)
  end

  test "one that its agent did not renew ends by itself, and a try that comes later does not go" do
    subscription = subscription_of(@agent, @url, ends_at: 10.minutes.from_now)
    @answer = [ 503, {}, [] ]
    receive n: 1
    run_jobs_for 10.minutes
    @got.clear
    run_jobs_for 1.hour

    assert_empty @got
    assert_equal "skipped", subscription.deliveries.sole.status
  end

  test "one that nobody approved leaves nothing behind when it ends" do
    subscription = subscription_of(@agent, @url, approved: false, ends_at: 10.minutes.from_now)
    receive n: 1
    travel 11.minutes
    assert_not subscription.approve(users(:one)), "the agent does not listen any more"

    assert_difference({ -> { Subscription.count } => -1, -> { Connection.count } => -1, -> { Delivery.count } => -1 }) { Subscription.clear_ended }
  end

  test "the sweep leaves what goes on, and ends what waits for a subscription that ended" do
    going, ended = subscription_of(@agent, @url), subscription_of(@agent, "#{@url}/other", ends_at: 1.minute.from_now)
    [ going, ended ].each { it.connection.pause }
    receive n: 1
    travel 2.minutes

    Subscription.clear_ended

    assert_equal %w[ pending skipped ], [ going, ended ].map { it.deliveries.sole.status }
  end

  test "the same agent, source and URL are the same subscription again, with its approval, and the secret of the agent" do
    subscription = subscription_of(@agent, @url)
    subscription.unsubscribe

    again = @agent.subscribe(sources(:github), url: @url, secret: OTHER_SECRET, ends_at: nil)
    receive n: 1
    run_due_jobs

    assert_equal [ subscription, true, nil ], [ again, again.approved?, again.ends_at ]
    assert_equal [ 1 ], @got
    assert signed?(@endpoint.requests.pop, OTHER_SECRET)
  end

  test "another URL, another source and another agent are another subscription, which waits for its own approval" do
    first = subscription_of(@agent, @url)
    other_source = Source.create!(name: "Stripe", kind: "stripe")
    others = [
      @agent.subscribe(sources(:github), url: "#{@url}/other", secret: SECRET, ends_at: nil),
      @agent.subscribe(other_source, url: @url, secret: SECRET, ends_at: nil),
      create_agent.subscribe(sources(:github), url: @url, secret: SECRET, ends_at: nil)
    ]

    assert_equal 4, [ first, *others ].map(&:uid).uniq.size
    assert others.all?(&:waiting?)
  end

  test "an hour has its cap, and what is past it waits and goes out oldest first" do
    subscription = subscription_of(@agent, @url)
    subscription.change_cap(10)
    (1..25).each { receive n: it }
    run_jobs_for 1.minute

    assert_equal (1..10).to_a, @got
    assert_equal [ :full, 15 ], [ subscription.connection.reload.hold, subscription.deliveries.pending.count ]
    assert_in_delta 1.hour, subscription.reload.full_until - Time.current, 61

    run_jobs_for 58.minutes
    assert_equal 10, @got.size

    run_jobs_for 2.minutes
    assert_equal (1..20).to_a, @got

    run_jobs_for 1.hour
    assert_equal (1..25).to_a, @got
  end

  test "postie gives up on nothing that waits for its hour, however long that takes" do
    stub_const(Delivery, :GIVE_UP_AFTER, 3.hours) do
      subscription_of(@agent, @url).change_cap(10)
      (1..60).each { receive n: it }
      run_jobs_for 6.hours
    end

    assert_equal (1..60).to_a, @got
  end

  test "no hour has more than its cap when events come all the time, and a new one does not take the place of an old one" do
    subscription = subscription_of(@agent, @url)
    subscription.change_cap(10)
    times = []
    @endpoint.requests.clear
    40.times do |n|
      receive(n:)
      before = @got.size
      run_jobs_for 3.minutes
      (@got.size - before).times { times << Time.current }
    end

    assert_equal (0...@got.size).to_a, @got
    sent = subscription.deliveries.delivered.order(:delivered_at).pluck(:delivered_at)
    assert sent.each_cons(11).all? { |first, *, last| last - first >= 1.hour }, "eleven within an hour"
    assert_operator sent.size, :>=, 20
  end

  test "a cap that a person changes counts at once" do
    subscription = subscription_of(@agent, @url)
    subscription.change_cap(10)
    (1..30).each { receive n: it }
    run_jobs_for 1.minute

    assert subscription.change_cap("20")
    run_jobs_for 1.minute
    assert_equal (1..20).to_a, @got

    assert_not subscription.change_cap("15")
    assert_equal [ "Per hour is not included in the list" ], subscription.errors.full_messages
  end

  test "the cap of one subscription does not hold another of the same agent" do
    full, other = subscription_of(@agent, @url), subscription_of(@agent, "#{@url}/other", source: Source.create!(name: "Stripe", kind: "stripe"))
    full.change_cap(10)
    (1..11).each { receive n: it }
    run_jobs_for 1.minute
    receive other.source, n: 100
    run_jobs_for 1.minute

    assert_equal [ *1..10, 100 ], @got
  end

  test "an agent that is down while its hour is full is not tried over and over" do
    subscription = subscription_of(@agent, @url)
    subscription.change_cap(10)
    (1..10).each { receive n: it }
    run_jobs_for 1.minute
    subscription.reload.update_columns(health: "down", failing_since: Time.current)
    receive n: 11
    run_jobs_for 50.minutes

    assert_equal 10, @got.size
    run_jobs_for 20.minutes
    assert_equal 11, @got.size
    assert subscription.reload.up?
  end

  test "a URL that is dead holds its own subscription, and no other of the same agent" do
    alive = start_agent_endpoint { |request| @got << JSON.parse(request.body)["data"]["n"]; [ 204, {}, [] ] }
    dead = start_agent_endpoint { [ 500, {}, [] ] }
    held = subscription_of(@agent, "#{dead.url}/events")
    subscription_of(@agent, "#{alive.url}/events", source: sources(:shop))

    (1..20).each do |n|
      receive(n:)
      receive(sources(:shop), n:)
      run_jobs_for 1.minute
      assert_equal n, @got.last
    end
    assert_equal [ :down, nil ], @agent.subscriptions.order(:id).map { it.connection.hold }
    assert_equal 20, held.deliveries.pending.count
    assert_operator dead.requests.size, :<, 20, "postie tries one that is down every 5 minutes"
  end

  test "a URL that comes back gets what waited, oldest first, and a new secret is tried at once" do
    answer = 401
    endpoint = start_agent_endpoint { |request| @got << JSON.parse(request.body)["data"]["n"] if answer == 204; [ answer, {}, [] ] }
    subscription = subscription_of(@agent, "#{endpoint.url}/events")
    (1..5).each { |n| receive(n:) }
    run_jobs_for 2.minutes
    assert_equal [ :down, "401 Unauthorized" ], [ subscription.reload.connection.hold, subscription.last_answer ]

    answer = 204
    @agent.subscribe(sources(:github), url: subscription.url, secret: OTHER_SECRET, ends_at: nil)
    run_jobs_for 2.seconds
    assert_equal [ 1, 2, 3, 4, 5 ], @got
    assert subscription.reload.up?
  end

  test "recovery goes on with the line of a subscription whose job was lost" do
    subscription = subscription_of(@agent, @url)
    (1..3).each { |n| receive(n:) }
    perform_enqueued_jobs(only: DeliveryJob)
    clear_enqueued_jobs
    travel 10.minutes
    Delivery.recover
    assert_equal [ [ "SubscriptionLineJob", [ subscription.id ] ] ], enqueued_jobs.map { [ it["job_class"], it[:args] ] }

    run_jobs_for 1.minute
    assert_equal [ 1, 2, 3 ], @got
  end

  test "an event that the agent never takes holds no other event" do
    endpoint = start_agent_endpoint { |request| JSON.parse(request.body)["data"]["n"].then { |n| n == 1 ? [ 400, {}, [] ] : (@got << n; [ 204, {}, [] ]) } }
    subscription = subscription_of(@agent, "#{endpoint.url}/events")
    (1..3).each { |n| receive(n:) }
    run_jobs_for 1.minute

    assert_equal [ [ 2, 3 ], nil ], [ @got, subscription.connection.hold ]
  end

  test "an event that the agent caused does not go back to it" do
    @agent.update!(acts_as: "Release-Bot, deploy[bot]")
    subscription = subscription_of(@agent, @url)
    [ "release-bot", "deploy[bot]", "octocat", nil ].each_with_index { |login, n| sources(:github).events.create!(headers: { "x-github-event" => "push" }, body: { n:, sender: { login: } }.to_json) }
    run_jobs_for 1.minute

    assert_equal [ 2, 3 ], @got
    assert_equal "release-bot caused this event, and that is Release bot itself. postie never sends an agent its own doing.", subscription.deliveries.skipped.first.last_error
  end

  test "Trello and Asana say who acted too, and an Asana webhook with the doing of someone else goes out" do
    @agent.update!(acts_as: "ana, 1201")
    subscription_of(@agent, @url)
    trello = ->(username) { { n: username, model: {}, action: { type: "createCard", memberCreator: { username: } } } }
    asana = ->(*gids) { { n: gids, events: gids.map { |gid| { action: "changed", resource: {}, user: gid && { gid: } } } } }
    [ trello["ana"], trello["ben"], asana["1201"], asana["1201", "1201"], asana["1201", "1300"], asana["1201", nil] ].each { receive(**it) }
    run_jobs_for 1.minute

    assert_equal [ "ben", [ "1201", "1300" ], [ "1201", nil ] ], @got
  end

  test "a webhook says who acted by what it looks like, or by the kind of its source" do
    @agent.update!(acts_as: "octocat")
    [ sources(:github), sources(:shop) ].each { subscription_of(@agent, @url, source: it) }
    payload = { sender: { login: "octocat" } }
    receive(n: "a GitHub source", **payload)
    sources(:shop).events.create!(headers: { "x-github-event" => "push" }, body: { n: "a GitHub webhook", **payload }.to_json)
    receive(sources(:shop), n: "neither", **payload)
    run_jobs_for 1.minute

    assert_equal [ "neither" ], @got
  end

  test "a login of a person elsewhere in the event is not who acted" do
    @agent.update!(acts_as: "octocat")
    subscription_of(@agent, @url)
    receive n: 1, issue: { user: { login: "octocat" } }, sender: { login: "ana" }
    sources(:github).events.create!(headers: { "x-github-event" => "push" }, body: { n: 2, pusher: { name: "octocat" }, sender: { login: "ana" } }.to_json)
    run_jobs_for 1.minute

    assert_equal [ 1, 2 ], @got
  end

  test "the address has no value of its query" do
    { "https://agent.example.com/hooks/a" => "https://agent.example.com/hooks/a", "https://agent.example.com/?key=a-secret&b=&c" => "https://agent.example.com/?key=••••••••&b=••••••••&••••••••" }.each do |url, address|
      assert_equal address, Subscription.new(url:).address
    end
  end

  [ "https://agent.example.com/hooks?key=1", "https://agent.example.com:8443/", "https://10.0.0.1/", "http://127.0.0.1:9000/a" ].each do |url|
    test "the URL #{url} can be one" do
      assert_empty errors_of(url:)
    end
  end

  {
    "http://agent.example.com/" => "must be an https:// URL with a host", "ftp://agent.example.com/" => "must be an https:// URL with a host",
    "agent.example.com" => "must be an https:// URL with a host", "https:///a" => "must be an https:// URL with a host", "" => "must be an https:// URL with a host",
    "https://agent.example.com/a b" => "is not a URL that a request can use", "mailto:ops" => "is not a URL that a request can use",
    "http://localhost:9000/" => "must be an https:// URL with a host", "http://127.0.0.1.example.com/" => "must be an https:// URL with a host",
    "http://agent.example.com/?http://127.0.0.1:9000/" => "must be an https:// URL with a host",
    "https://user:password@agent.example.com/" => "must not have a user, a password or a part after #", "https://agent.example.com/#a" => "must not have a user, a password or a part after #",
    "https://agent.example.com/#{"a" * 2048}" => "must have at most 2048 characters"
  }.each do |url, message|
    test "the URL #{url.truncate(50)} cannot be one" do
      assert_equal [ message ], errors_of(url:)[:url]
    end
  end

  [ 24, 32, 64 ].each do |size|
    test "a secret of #{size} bytes can sign" do
      assert_empty errors_of(secret: "whsec_#{Base64.strict_encode64("a" * size)}")
    end
  end

  [ nil, "", "a" * 40, "whsec_", "whsec_#{Base64.strict_encode64("a" * 23)}", "whsec_#{Base64.strict_encode64("a" * 65)}", "whsec_#{"a" * 41}!", "WHSEC_#{Base64.strict_encode64("a" * 32)}" ].each do |secret|
    test "the secret #{secret.inspect} cannot" do
      assert_equal [ "must be whsec_ and the base64 of 24 to 64 random bytes" ], errors_of(secret:)[:secret]
    end
  end

  test "the database has neither the URL nor a secret as they are" do
    subscription = subscription_of(@agent, "#{@url}/hooks?key=a-secret")
    subscription.renew(secret: OTHER_SECRET, ends_at: nil)
    row = Subscription.lease_connection.select_one("SELECT * FROM subscriptions WHERE id = #{subscription.id}").values.join(" ")

    assert_no_match(/127\.0\.0\.1|a-secret|whsec/, row)
  end

  test "nobody connects a source to an agent by hand, or moves what it asked for" do
    by_hand = Connection.new(source: sources(:github), destination: @agent, transform: Transform.starter("agent"))
    assert by_hand.invalid?
    assert_equal [ "Destination is an AI agent, which subscribes to a source by itself" ], by_hand.errors.full_messages

    connection = subscription_of(@agent, @url).connection
    assert_not connection.update(source: Source.create!(name: "Stripe"))
    assert_not connection.reload.update(destination: destinations(:deploys))
    assert connection.reload.update(transform: sending("Hello").then { |flow| flow.deep_dup.tap { it["steps"][0]["fields"] = { "data" => it["steps"][0]["fields"].values.first } } })

    other = Connection.create!(source: sources(:github), destination: destinations(:deploys), transform: Transform.starter("slack"))
    other.destination = @agent
    assert other.invalid?
  end

  private
    def errors_of(**attributes)
      Subscription.new(url: "https://agent.example.com/", secret: SECRET, **attributes).tap(&:validate).errors.to_hash.slice(:url, :secret)
    end
end
