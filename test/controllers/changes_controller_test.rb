require "test_helper"

class ChangesControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:one)
    @source, @destination = sources(:github), destinations(:deploys)
  end

  test "a change of a message has no undo, and the page says where the old one is" do
    connection = Connection.create!(source: @source, destination: @destination, transform: sending("A push"))
    patch connection_path(connection), params: { connection: { transform: sending("Another push").to_json } }

    get changes_path
    assert_equal "one@example.com changed the message of github to deploys", lines.first
    assert_select ".change button", text: "Undo", count: 0
    assert_select ".changes-foot", /take an earlier message from History on the page of its connection/

    get edit_connection_path(connection)
    assert_select ".editor-history summary", /History\s+1 earlier version/
    assert_equal sending("A push"), connection.versions.second.transform
  end

  test "without a change the page says so" do
    get changes_path

    assert_response :ok
    assert_select "h1", "No change yet"
    assert_equal [ [ "See the wire", root_path ] ], css_select("main .button").map { [ it.text, it["href"] ] }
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
    assert_select ".changes-foot", /\ATimes are UTC\./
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
    watch = Watch.for_new_source(name: "Releases", url: "https://status.example.com/feed.xml").tap(&:save!)
    connection, mail = connect(@source, @destination), Destination::Mail.create!(name: "On call", address: "ops@example.com")
    mina = User.create!(email_address: "mina@example.com", full_name: "Mina Park")

    {
      -> { } => "added the user Mina Park Email address mina@example.com",
      -> { Destination::Http.create!(name: "ledger", url: "https://api.example.com/in", sign_in: "none") } => "added the destination ledger HTTP endpoint at example.com",
      -> { Source.create!(name: "Stripe", kind: "stripe") } => "added the source Stripe",
      -> { @source.update!(kind: "stripe") } => "changed the kind of github GitHub Stripe",
      -> { @source.update!(kind: "github", name: "GitHub main") } => "changed the kind of GitHub main Name github GitHub main Kind Stripe GitHub",
      -> { connect(@source, @destination) } => "connected GitHub main to deploys",
      -> { sources(:shop).update!(signature_check: "stripe") } => "turned on signature checks for shop Stripe",
      -> { sources(:shop).paste_signing_secret("whsec_1") } => "saved the signing secret of shop",
      -> { sources(:shop).update!(signature_check: nil) } => "turned off signature checks for shop Signature check Stripe none Signing secret removed",
      -> { http.update!(token: "canary-2") } => "changed the setup of orders Token",
      -> { mail.update!(address: "dev@example.com") } => "changed the setup of On call To changed, at example.com",
      -> { http.update!(sign_in: "none", url: "https://api.example.com/in") } => "changed the setup of orders Endpoint URL changed, at example.com Sign in Bearer token No sign-in Token removed",
      -> { watch.change(every: 60) } => "changed how often postie checks Releases Minutes between checks 15 60",
      -> { connection.update!(source: sources(:shop)) } => "moved shop to deploys Source GitHub main shop",
      -> { connection.pause } => "paused shop to deploys",
      -> { connection.resume } => "resumed shop to deploys",
      -> { mina.update_handles([ { kind: "github", name: "mina" } ]) } => "changed the handles of Mina Park GitHub login mina",
      -> { mina.deactivate } => "deactivated Mina Park",
      -> { sources(:shop).destroy! } => "deleted the source shop Generic webhook Went with it shop to deploys"
    }.each do |change, line|
      change.call
      get changes_path

      assert_equal "one@example.com #{line}", lines.first
    end
  end

  test "a URL that is replaced, and one that stops, say how long the old one has" do
    travel_to Time.utc(2026, 12, 19, 9, 30)
    @source.replace_token(keep: 1.day)
    @source.retired_credentials.sole.destroy!
    get changes_path

    assert_equal [ "one@example.com stopped the old URL of github Old URL had until 09:30 UTC on December 20",
      "one@example.com replaced the URL of github Old URL works until 09:30 UTC on December 20" ], lines
  end

  test "an undo says of what, and the change that it took back says that it is undone" do
    @source.update!(name: "GitHub main")
    Change::Undo.new(Change.last, by: users(:one)).run
    get changes_path

    assert_equal [ "one@example.com undid “Renamed by one@example.com” on github", "one@example.com renamed GitHub main Undone github GitHub main" ], lines
    assert_select ".change button", false

    Change.first.delete
    get changes_path
    assert_equal [ "one@example.com undid a change of github Name GitHub main github" ], lines
  end

  test "what is about to go says so, and the one that goes first has the button to press now" do
    connect(@source, @destination)
    Watch.for_new_source(name: "Releases", url: "https://status.example.com/feed.xml").tap(&:save!)
    [ @source, @destination, Source.find_by!(name: "Releases") ].each(&:delete_later)
    get changes_path

    assert_equal [ "one@example.com deleted the source Releases Watched URL at example.com Goes in n s It is still there, and works as before.",
      "one@example.com deleted the destination deploys Slack Goes in n s It is still there, and works as before. Goes with it github to deploys",
      "one@example.com deleted the source github GitHub Goes in n s It is still there, and works as before. Goes with it github to deploys" ],
      lines.first(3).map { it.sub(/\d+ s/, "n s") }
    assert_equal [ "button-secondary", "button-secondary", "button-primary" ], css_select(".change button").map { it["class"][/button-(primary|secondary)/] }

    Change::Undo.new(Change.leaving.find_by!(subject: @destination), by: users(:one)).run
    get changes_path
    assert_includes lines, "one@example.com deleted the destination deploys Slack Undone", "Nothing went with it."
  end

  test "every list of the setup leads to the log, and the page of a source or a destination says who changed it last" do
    connection = connect(@source, @destination)
    @source.update!(name: "GitHub main")
    connection.update!(transform: sending("Another push"))

    { sources_path => "source", destinations_path => "destination", connections_path => "connection", users_path => "user" }.each do |path, kind|
      get path

      assert_select ".page-header a[href=?]", changes_path(at: kind), "Changes"
      assert_select ".last-change", false
    end

    { source_path(@source) => "Last change just now by one@example.com", edit_destination_path(@destination) => "Message changed by one@example.com now · GitHub main to deploys" }.each do |path, words|
      get path

      link = css_select(".facts-aside a, .last-change").sole
      assert_equal words, link.text.squish
      get link["href"]
      assert_select ".change", minimum: 1
    end
  end

  test "the log shows the changes of one person, of one kind of thing, or of one thing with all that it touches" do
    connection = connect(@source, @destination)
    @source.update!(name: "GitHub main")
    sources(:shop).update!(name: "Store")
    Current.set(actor: users(:two)) { @destination.update!(name: "releases") }
    Current.set(actor: "postie") { @source.update!(kind: "stripe") }

    { {} => 5, { by: users(:two).id } => 1, { by: "postie" } => 1, { by: "Okta" } => 0, { at: "source" } => 3, { at: "source:#{@source.id}" } => 3,
      { at: "destination:#{@destination.id}" } => 2, { at: connection.change_place } => 1, { at: "source", by: users(:one).id } => 2,
      { at: "'; DROP" } => 5, { at: "nothing:1" } => 0, { at: "nothing" } => 0, { by: "\0" } => 5, { by: "9" * 30 } => 0 }.each do |filter, count|
      get changes_path(filter)

      assert_response :ok, filter.to_s
      assert_select ".change", count, filter.to_s
      assert_select ".empty-state", /No change here matches/ if count.zero?
    end

    get changes_path(at: "source:#{@source.id}", by: users(:one).id)
    assert_select "#at option[selected]", "GitHub main"
    assert_select "#by option[selected]", "one@example.com"
    assert_equal [ "Anyone", "one@example.com", "postie", "two@example.com" ], css_select("#by option").map(&:text)
  end

  test "the log names a person by the full name they had then, and its filters by the name and the address they have now" do
    Current.set(actor: users(:two)) { @destination.update!(name: "releases") }
    users(:two).update!(full_name: "Grace Hopper")
    Current.set(actor: users(:two)) { @source.update!(name: "GitHub main") }
    Current.set(actor: users(:no_password)) { @source.update!(name: "GitHub releases") }
    users(:no_password).update!(full_name: "Ada Lovelace")

    get changes_path

    assert_equal [ "no-password@example.com renamed", "Grace Hopper renamed", "two@example.com renamed" ], lines.map { it[/.* renamed/] }
    assert_equal [ "Anyone", "Ada Lovelace (no-password@example.com), earlier no-password@example.com", "Grace Hopper (two@example.com), earlier two@example.com" ],
      css_select("#by option").map(&:text)
    assert_equal [ "Ada Lovelace (no-password@example.com)", "Grace Hopper (two@example.com)", "deactivated@example.com", "one@example.com" ],
      css_select("#at optgroup[label=Users] option").map(&:text)

    users(:deactivated).update!(full_name: "Grace\u00A0 hopper\u200B ")
    get changes_path
    assert_match(/\AGrace Hopper \(two@example\.com\) renamed/, lines.second, "The other one changed nothing, and reads the same.")
  end

  test "the Who filter gives a person by the name they have now, then by every other name of theirs in the log, newest first" do
    users(:two).update!(full_name: "Grace Brewster")
    Current.set(actor: users(:two)) { @destination.update!(name: "releases") }
    users(:two).update!(full_name: "Grace Murray")
    Current.set(actor: users(:two)) { @source.update!(name: "GitHub main") }
    users(:two).update!(full_name: "Grace Hopper")

    get changes_path

    assert_equal [ "Anyone", "Grace Hopper (two@example.com), earlier Grace Murray (two@example.com) and Grace Brewster (two@example.com)" ],
      css_select("#by option").map(&:text)
  end

  test "two people of one name, a person named like the owner's address and one named like a program are told apart by their own addresses" do
    users(:two).update!(full_name: "Alex Kim")
    users(:no_password).update!(full_name: "Alex Kim")
    users(:deactivated).update!(full_name: "one@example.com")
    Current.set(actor: users(:two)) { @destination.update!(name: "releases") }
    Current.set(actor: users(:no_password)) { @source.update!(name: "GitHub main") }
    Current.set(actor: users(:one)) { users(:deactivated).reactivate }

    get changes_path

    assert_equal [ "one@example.com reactivated one@example.com (deactivated@example.com)", "Alex Kim (no-password@example.com) renamed GitHub main github GitHub main",
      "Alex Kim (two@example.com) renamed releases deploys releases" ], lines
    assert_select "button[aria-label=?]", "Undo: Alex Kim (two@example.com) renamed releases"
    assert_equal [ "Anyone", "Alex Kim (no-password@example.com)", "Alex Kim (two@example.com)", "one@example.com" ], css_select("#by option").map(&:text)
    assert_equal [ "Alex Kim (no-password@example.com)", "Alex Kim (two@example.com)", "one@example.com (deactivated@example.com)", "one@example.com" ],
      css_select("#at optgroup[label=Users] option").map(&:text)

    users(:two).update!(full_name: "postie")
    Current.set(actor: users(:two)) { Change::Undo.new(Change.find_by!(subject: @source), by: users(:two)).run }
    get changes_path
    assert_match(/\Apostie \(two@example\.com\) undid/, lines.first)
  end

  test "a thing that is gone keeps its line and its filter" do
    @source.update!(name: "GitHub main")
    place = @source.change_place
    @source.destroy!
    get changes_path(at: place)

    assert_select "#at option[selected]", "GitHub main"
    assert_select ".change", 2
    assert_select ".change a, .change button", false
  end

  test "the page of a thing says what was undone there, and names the people as the log does" do
    users(:one).update!(full_name: "Ada Lovelace")
    users(:two).update!(full_name: "Grace Hopper")
    Current.set(actor: users(:one)) { @source.update!(name: "GitHub main") }
    Current.set(actor: users(:two)) { Change::Undo.new(Change.last, by: users(:two)).run }

    get source_path(@source)
    assert_select ".facts-aside a", "“Renamed by Ada Lovelace” undone just now by Grace Hopper"
    users(:deactivated).update!(full_name: "Grace Hopper")
    Change.first.delete
    get source_path(@source)
    assert_select ".facts-aside a", "A change undone just now by Grace Hopper (two@example.com)"
  end

  test "the pages of something that is gone lead to who deleted it" do
    connection = connect(@source, @destination)
    @source.destroy!

    { source_path(@source) => "source", edit_source_path(@source) => "source", edit_connection_path(connection) => "connection" }.each do |page, thing|
      get page

      assert_redirected_to changes_path(at: "#{thing}:#{page[/\d+/]}")
      follow_redirect!
      assert_select ".alert", "This #{thing} is deleted."
      assert_select ".change", /one@example\.com deleted the source github/
    end

    patch connection_path(connection), params: { connection: { transform: "{}" } }
    assert_redirected_to changes_path(at: connection.change_place)
    follow_redirect!

    watch = Watch.for_new_source(name: "Releases", url: "https://status.example.com/feed.xml").tap(&:save!)
    watch.source.destroy!
    [ edit_watch_path(watch), source_path(watch.source) ].each do |page|
      get page
      assert_redirected_to changes_path(at: watch.source.change_place)
      follow_redirect!
      assert_select ".alert", "This source is deleted."
    end
    get edit_watch_path(0)
    assert_response :not_found

    get edit_destination_path(@destination)
    assert_response :ok
    get source_path(0)
    assert_response :not_found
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
      get "/changes?before[]=1&at[]=source&by[]=1"
      assert_response :ok
      get "/changes?before[a]=1&at[a]=source&by[a]=1"
      assert_response :ok
    end
  end

  test "more connections that moved, and more watched URLs, take no more queries" do
    queries = [ 2, 6 ].map do |count|
      count.times do |i|
        Watch.for_new_source(name: "watch #{i}", url: "https://status.example.com/feed.xml").tap(&:save!).change(every: 60)
        connection = Connection.create!(source: @source, destination: @destination, transform: sending("A push"))
        connection.update!(source: Source.create!(name: "shop #{i}"), destination: Destination::Slack.create!(name: "team #{i}", webhook_url: "https://hooks.slack.com/services/T00000000/B00000000/secret"))
      end

      sent = 0
      ActiveSupport::Notifications.subscribed(->(*, payload) { sent += 1 unless payload[:cached] || payload[:name] == "SCHEMA" }, "sql.active_record") { get changes_path }
      assert_select ".change button", text: "Undo", minimum: count
      sent
    end

    assert_operator queries.last, :<=, queries.first
  end

  test "Okta, another program that speaks SCIM, a password link and a first sign-in with SSO name who made the change" do
    Rails.configuration.x.scim.token = "scim-token"
    { "Okta SCIM Client 1.0.0" => [ users(:two), false ], "provisioner/2" => [ users(:deactivated), true ] }.each do |agent, (user, active)|
      body = { Operations: [ { op: "replace", path: "active", value: active } ] }.to_json
      patch scim_user_path(user), params: body, headers: { "Authorization" => "Bearer scim-token", "Content-Type" => "application/scim+json", "User-Agent" => agent }
      assert_response :ok
    end
    without_sso { patch password_path(users(:no_password).password_reset_token), params: { user: { password: "a long password", password_confirmation: "a long password" } } }
    User.find_or_link_by_oidc(issuer: "https://idp.example.com", subject: "jun", email_address: "no-password@example.com", email_verified: true)
    User.find_or_link_by_oidc(issuer: "https://idp.example.com", subject: "jun", email_address: "no-password@example.com", email_verified: true)

    assert_equal [
      [ "Okta", "deactivated", "two@example.com" ], [ "SCIM", "reactivated", "deactivated@example.com" ],
      [ "no-password@example.com", "set the password of", "no-password@example.com" ], [ "no-password@example.com", "linked SSO to", "no-password@example.com" ]
    ], Change.order(:id).map { [ it.actor_name, it.did, it.subject_name ] }
    assert_equal [ "Password", "SSO" ], Change.last.aspects.map(&:label)
  ensure
    Rails.configuration.x.scim.token = nil
  end

  test "a person who lets in the first request of a source has set its kind, and one who lets in another one changed nothing" do
    source = Source.create!(name: Source::FIRST_NAME).tap { it.update_columns(kind: nil) }
    2.times { source.refused_requests.create!(status: 401, reason: "Refused.", request_method: "POST", url: "http://www.example.com", query_string: "", headers: { "content-type" => "application/json", "x-github-event" => "push" }, size: 2, body: "{}", passes: true) }

    assert_difference(-> { Change.count }, 1) { post source_admission_path(source) }
    assert_equal 2, source.events.count
    assert_equal [ "one@example.com", "set the kind of" ], Change.last.then { [ it.actor_name, it.did ] }
  end

  private
    # What each line says after its time, and without its button.
    def lines
      css_select(".change-words").map { it.text.squish }
    end

    def connect(source, destination)
      Connection.create!(source:, destination:, transform: sending("A push"))
    end
end
