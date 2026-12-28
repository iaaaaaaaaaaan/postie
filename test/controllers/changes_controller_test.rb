require "test_helper"

class ChangesControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:one)
    @source, @destination = sources(:github), destinations(:deploys)
  end

  test "without a change the page says so" do
    get changes_path

    assert_response :ok
    assert_select "h1", "No change yet"
    assert_equal [ [ "See the wire", wire_path ] ], css_select("main .button").map { [ it.text, it["href"] ] }
    assert_select "form.change-filters", false
  end

  test "a change on a page is in the log, with who, what, when and what it was before" do
    travel_to Time.utc(2026, 12, 19, 9, 30)
    patch source_path(@source), params: { source: { name: "GitHub main" } }
    get changes_path

    assert_select ".change[data-controller=steady][data-action='turbo:submit-start->steady#press turbo:before-morph-attribute->steady#keep']", 1 do
      assert_select "time[title*='2026']", "Today, 09:30"
      assert_equal "one@example.com renamed GitHub main github GitHub main", lines.sole
      assert_select "a[href=?]", source_path(@source), "GitHub main"
      assert_select ".change-rest svg[aria-label=to]"
      assert_select "button.button-secondary[aria-label=?]", "Undo: one@example.com renamed GitHub main", "Undo"
    end
    assert_equal [ "Who", "Where" ], css_select(".change-filters select").pluck("aria-label")
  end

  test "the days that are near have words, in the zone of the person" do
    travel_to Time.utc(2026, 12, 19, 18, 45) # In Seoul it is the next day already.
    [ 0, 5, 20, 40 ].each { |hours| @source.update!(name: "name #{hours}") && Change.last.update_columns(created_at: hours.hours.ago) }
    cookies["time_zone"] = "Asia/Seoul"
    get changes_path

    assert_equal [ "Dec 18, 11:45", "Yesterday, 07:45", "Yesterday, 22:45", "Today, 03:45" ], css_select(".change > time").map(&:text)
  end

  test "a second line says what the sentence does not, and nothing where that is all" do
    http = Destination::Http.create!(name: "orders", url: "https://api.example.com/orders", sign_in: "bearer", token: "canary")
    connection = connect(@source, @destination)
    mina = User.create!(email_address: "mina@example.com")

    {
      -> { Source.create!(name: "Topic", kind: "sns") } => "added the source Topic",
      -> { @source.update!(kind: "sns") } => "changed the kind of github GitHub Amazon SNS",
      -> { @source.update!(kind: "generic", name: "Shop") } => "changed the kind of Shop Kind Amazon SNS Generic webhook Name github Shop",
      -> { @source.update!(signature_check: "generic") } =>
        "turned on signature checks for Shop Signing secret changed",
      -> { @source.replace_token } => "replaced the URL of Shop",
      -> { http.update!(token: "canary-2") } => "changed the setup of orders Token changed",
      -> { http.update!(name: "ledger", url: "https://api.example.com/in") } => "renamed ledger Name orders ledger Endpoint URL changed",
      -> { connection.update!(transform: sending("Paid")) } => "changed the message of Shop to deploys",
      -> { connection.update!(source: sources(:shop)) } => "changed the source of shop to deploys Shop shop",
      -> { connection.pause } => "paused shop to deploys",
      -> { mina.update!(oidc_issuer: "https://id.example.com", oidc_subject: "mina", password: "a long password") } =>
        "linked SSO to mina@example.com Password changed",
      -> { mina.update!(email_address: "mina.park@example.com") } =>
        "changed the email address of mina.park@example.com mina@example.com mina.park@example.com",
      -> { sources(:shop).delete_later } => "deleted the source shop Also deleted shop to deploys",
      -> { Change.last.undo } => "restored the source shop"
    }.each do |change, line|
      change.call
      get changes_path

      assert_equal "one@example.com #{line}", lines.first
    end
  end

  test "a line says the same when the things are gone or have other names" do
    http = Destination::Http.create!(name: "orders", url: "https://api.example.com/orders")
    http.update!(url: "https://api.example.com/in")
    connect(@source, @destination).update!(source: sources(:shop))
    before = lines_of_the_log
    @source.update!(name: "GitHub main")
    delete_for_good sources(:shop), http

    assert_equal before, lines_of_the_log.last(before.size)
    assert_equal [
      "one@example.com changed the source of shop to deploys github shop",
      "one@example.com changed the setup of orders Endpoint URL changed"
    ], before.values_at(0, 2)
  end

  test "a line of an older postie says who did it, and to what" do
    Change.create!(
      project: @source.project,
      subject: @source,
      subject_name: "github",
      action: "updated",
      actor_name: "mina@example.com"
    )
    get changes_path

    assert_equal [ "mina@example.com changed the setup of github" ], lines
    assert_select ".change button", false
  end

  test "an undo that sends messages says so on its button" do
    connection = connect(@source, @destination)
    connection.pause
    2.times { @source.receive(Webhook.new(body: "{}")) }
    get changes_path

    assert_select ".change button", "Undo and send 2"
    assert_select ".change button[aria-label=?]", "Undo and send 2: one@example.com paused github to deploys"
  end

  test "what is deleted has no other undo than that of its deletion, and no link" do
    @source.update!(name: "GitHub main")
    @source.delete_later
    get changes_path

    assert_equal [ "Undo: one@example.com deleted the source GitHub main" ], css_select(".change button").pluck("aria-label")
    assert_select ".change a", false
  end

  test "every list of the setup leads to the log, and the page of a source or a destination says who changed it last" do
    connection = connect(@source, @destination)
    @source.update!(name: "GitHub main")
    Current.set(actor: "Mina Park") { connection.pause }

    { sources_path => "source", destinations_path => "destination", connections_path => "connection", users_path => "user" }.each do |path, kind|
      get path

      assert_select ".page-header a[href=?]", changes_path(at: kind), "Changes"
    end

    [ source_path(@source), edit_destination_path(@destination) ].each do |path|
      get path

      link = css_select(".facts-aside a").sole
      assert_equal "Last change just now by Mina Park", link.text.squish
      get link["href"]
      assert_match(/\AMina Park paused/, lines.first)
    end
  end

  test "the log shows the changes of one person, of one kind of thing, or of one thing with its connections" do
    connection = connect(@source, @destination)
    @source.update!(name: "GitHub main")
    sources(:shop).update!(name: "Store")
    Current.set(actor: users(:two)) { @destination.update!(name: "releases") }
    Current.set(actor: "postie") { @source.update!(kind: "sns") }

    {
      {} => 5,
      { by: "two@example.com" } => 1,
      { by: "postie" } => 1,
      { by: "SCIM" } => 0,
      { at: "source" } => 3,
      { at: @source.change_place } => 3,
      { at: @destination.change_place } => 2,
      { at: connection.change_place } => 1,
      { at: "source", by: "one@example.com" } => 2,
      { at: "'; DROP" } => 5,
      { at: "nothing:1" } => 0,
      { at: "nothing" } => 0,
      { by: "\0" } => 5
    }.each do |filter, count|
      get changes_path(filter)

      assert_response :ok, filter.to_s
      assert_select ".change", count, filter.to_s
      assert_select ".empty-state", /No change here matches/ if count.zero?
    end

    get changes_path(at: @source.change_place, by: "one@example.com")
    assert_select "#at option[selected]", "GitHub main"
    assert_select "#by option[selected]", "one@example.com"
    assert_equal [ "Anyone", "one@example.com", "postie", "two@example.com" ], css_select("#by option").map(&:text)
  end

  test "a thing that is gone keeps its lines and its place in the filter" do
    @source.update!(name: "GitHub main")
    delete_for_good @source
    get changes_path(at: @source.change_place)

    assert_select "#at option[selected]", "GitHub main"
    assert_select ".change", 2
    assert_select ".change a, .change button", false
  end

  test "older changes are a press away" do
    stub_const(Change, :PAGE, 2) do
      3.times { |i| @source.update!(name: "name #{i}") }
      get changes_path(at: "source")
      assert_equal [ "name 2", "name 1" ], css_select(".change a").map(&:text)

      get css_select("a").find { it.text == "Show older changes" }["href"]
      assert_equal [ "name 0" ], css_select(".change a").map(&:text)
      assert_select "a", text: "Show older changes", count: 0

      get changes_path(before: Change.minimum(:id))
      assert_select ".empty-state", /There is no older change/
      assert_select ".empty-state a[href=?]", changes_path, "Show the newest changes"
      get changes_path(before: "x" * 10)
      assert_response :ok
      get changes_path(before: "9" * 30)
      assert_response :ok
      get changes_path(before: [ 1 ], at: [ "source" ], by: [ 1 ])
      assert_response :ok
      get changes_path(before: { a: 1 }, at: { a: "source" }, by: { a: 1 })
      assert_response :ok
    end
  end

  test "SCIM, a password link and a first sign-in with SSO name who made the change" do
    Rails.configuration.x.scim.token = "scim-token"
    body = { Operations: [ { op: "replace", path: "active", value: false } ] }.to_json
    patch scim_user_path(users(:two)), params: body, headers: { "Authorization" => "Bearer scim-token", "Content-Type" => "application/scim+json" }
    assert_response :ok
    without_sso { patch password_path(users(:no_password).password_reset_token), params: { user: { password: "a long password", password_confirmation: "a long password" } } }
    2.times do
      User.find_or_link_by_oidc(issuer: "https://idp.example.com", subject: "jun", email_address: "no-password@example.com", email_verified: true)
    end

    assert_equal [
      "SCIM deactivated two@example.com",
      "no-password@example.com changed the password of no-password@example.com",
      "no-password@example.com linked SSO to no-password@example.com"
    ], Change.order(:id).map(&:sentence)
  ensure
    Rails.configuration.x.scim.token = nil
  end

  test "a person who lets in the first request of a source has set its kind, and one who lets in another one changed nothing" do
    source = Source.create!(name: Source::FIRST_NAME).tap { it.update_columns(kind: nil) }
    2.times { source.refused_requests.create!(status: 401, reason: "Refused.", request_method: "POST", query_string: "", headers: { "content-type" => "application/json", "x-github-event" => "push" }, size: 2, body: "{}", passes: true) }

    assert_difference(-> { Change.count }, 1) { post source_admission_path(source) }
    assert_equal 2, source.events.count
    assert_equal "one@example.com changed the kind of GitHub", Change.last.sentence
  end

  private
    def lines_of_the_log
      get changes_path
      lines
    end

    # What each line says after its time, and without its button.
    def lines
      css_select(".change-words").map { it.text.squish }
    end

    def connect(source, destination)
      Connection.create!(source:, destination:, transform: sending("A push"))
    end
end
