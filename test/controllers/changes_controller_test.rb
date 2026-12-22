require "test_helper"

class ChangesControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:one)
    @source, @destination = sources(:github), destinations(:deploys)
  end

  test "a change of a message says where the old one is, and it is there" do
    connection = Connection.create!(source: @source, destination: @destination, transform: sending("A push"))
    patch connection_path(connection), params: { connection: { transform: sending("Another push").to_json } }

    get changes_path
    assert_select ".change", /changed the message of github to deploys.*No undo: the log keeps no message, because its code can have a key in it\. The page of the connection has the last 20 under History\./m

    get edit_connection_path(connection)
    assert_select ".editor-history summary", /History\s+1 earlier version/
    assert_equal sending("A push"), connection.versions.second.transform
  end

  test "without a change the page says so" do
    get changes_path

    assert_response :ok
    assert_select "h1", "Changes"
    assert_select ".empty-state", /No change yet/
    assert_select ".change", false
  end

  test "a change on a page is in the log, with who, what, when and what it was before" do
    patch source_path(@source), params: { source: { name: "GitHub main" } }
    travel 3.hours
    get changes_path

    assert_select ".change", 1 do
      assert_select "p", /\Aone@example\.com renamed GitHub main\s+3 h ago\z/
      assert_select "a[href=?]", source_path(@source), "GitHub main"
      assert_select "dl", /Name github GitHub main/ do
        assert_select "del", "github"
        assert_select "svg[aria-label=to]"
        assert_select "ins", "GitHub main"
      end
      assert_select "button[aria-label=?]", "Undo: one@example.com renamed GitHub main"
    end
  end

  test "every page of the setup leads to the log, and says who changed each thing last" do
    connection = connect(@source, @destination)
    users(:two).deactivate
    @source.update!(name: "GitHub main")
    connection.update!(transform: sending("Another push"))

    {
      sources_path => [ "source", "Message changed by one@example.com now · GitHub main to deploys" ],
      destinations_path => [ "destination", "Message changed by one@example.com now · GitHub main to deploys" ],
      connections_path => [ "connection", "Message changed by one@example.com now" ],
      users_path => [ "user", "Deactivated by one@example.com now" ],
      source_path(@source) => [ nil, "Message changed by one@example.com now · GitHub main to deploys" ],
      edit_destination_path(@destination) => [ nil, "Message changed by one@example.com now · GitHub main to deploys" ]
    }.each do |path, (kind, words)|
      get path

      assert_select ".page-header a[href=?]", changes_path(at: kind), "Changes" if kind
      link = css_select(".last-change").find { it.text.squish == words }
      assert link, "#{path} has #{css_select(".last-change").map { it.text.squish }}"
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

  test "the log names a person by the name they had then, and its filters by the name they have now" do
    Current.set(actor: users(:two)) { @destination.update!(name: "releases") }
    users(:two).update!(full_name: "Grace Hopper")
    Current.set(actor: users(:two)) { @source.update!(name: "GitHub main") }
    Current.set(actor: users(:no_password)) { @source.update!(name: "GitHub releases") }
    users(:no_password).update!(full_name: "Ada Lovelace")

    get changes_path

    assert_equal [ "no-password@example.com", "Grace Hopper (two@example.com)", "two@example.com" ], css_select(".change strong").map(&:text)
    assert_equal [ "Anyone", "Ada Lovelace (no-password@example.com), earlier no-password@example.com", "Grace Hopper (two@example.com), earlier two@example.com" ],
      css_select("#by option").map(&:text)
    assert_equal [ "Ada Lovelace (no-password@example.com)", "Grace Hopper (two@example.com)", "deactivated@example.com", "one@example.com" ],
      css_select("#at optgroup[label=Users] option").map(&:text)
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

  test "two people of one name, and a person named like the owner's address, are told apart by their own addresses" do
    users(:two).update!(full_name: "Alex Kim")
    users(:no_password).update!(full_name: "Alex Kim")
    users(:deactivated).update!(full_name: "one@example.com")
    Current.set(actor: users(:two)) { @destination.update!(name: "releases") }
    Current.set(actor: users(:no_password)) { @source.update!(name: "GitHub main") }
    Current.set(actor: users(:one)) { users(:deactivated).reactivate }

    get changes_path

    assert_equal [ "one@example.com reactivated one@example.com (deactivated@example.com) now", "Alex Kim (no-password@example.com) renamed GitHub main now",
      "Alex Kim (two@example.com) renamed releases now" ], css_select(".change-words > p:first-child").map { it.text.squish }
    assert_equal [ "Anyone", "Alex Kim (no-password@example.com)", "Alex Kim (two@example.com)", "one@example.com" ], css_select("#by option").map(&:text)
    assert_equal [ "Alex Kim (no-password@example.com)", "Alex Kim (two@example.com)", "one@example.com (deactivated@example.com)", "one@example.com" ],
      css_select("#at optgroup[label=Users] option").map(&:text)
  end

  test "a thing that is gone keeps its line and its filter" do
    @source.update!(name: "GitHub main")
    place = @source.change_place
    @source.destroy!
    get changes_path(at: place)

    assert_select "#at option[selected]", "GitHub main"
    assert_select ".change", 2
    assert_select ".change a", false
    assert_select ".change-note", /No undo: GitHub main is deleted\./
    assert_select ".change-note", /No undo: Its events and connections went with it\./
  end

  test "a row says what was undone there" do
    @source.update!(name: "GitHub main")
    Current.set(actor: users(:two)) { Change::Undo.new(Change.last, by: users(:two)).run }

    get sources_path
    assert_select ".last-change", "“Renamed by one@example.com” undone by two@example.com now"
    Change.first.delete
    get sources_path
    assert_select ".last-change", "A change undone by two@example.com now"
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
      assert_equal [ "name 2", "name 1" ], css_select(".change ins").map(&:text)

      get css_select("a").find { it.text == "Show older changes" }["href"]
      assert_equal [ "name 0" ], css_select(".change ins").map(&:text)
      assert_select "a", text: "Show older changes", count: 0

      get changes_path(before: Change.minimum(:id))
      assert_select ".empty-state", /There is no older change/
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

  test "only a person who is signed in sees the log, or undoes a change" do
    @source.update!(name: "GitHub main")
    sign_out

    get changes_path
    assert_redirected_to new_session_path
    post change_undo_path(Change.last)
    assert_redirected_to new_session_path
    assert_equal "GitHub main", @source.reload.name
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
    def connect(source, destination)
      Connection.create!(source:, destination:, transform: sending("A push"))
    end
end
