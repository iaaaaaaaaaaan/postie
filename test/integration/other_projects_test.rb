require "test_helper"
require_relative "../test_helpers/delivery_test_helper"
require_relative "../test_helpers/flow_parts_test_helper"

# Somebody who is in one project opens every address, and names the things of another project in each way that there is.
# What they get must be what they would get without that other project. All that is in a project here has one id, so the
# id names a thing of that project wherever it stands.
class OtherProjectsTest < ActionDispatch::IntegrationTest
  include DeliveryTestHelper, FlowPartsTestHelper

  MINE = 8_000_001
  THEIRS = 9_000_001
  NOWHERE = 9_900_001

  # Whoever adds an address outside of the projects thinks about who may open it, and writes it down here.
  OF_NO_PROJECT = %w[
    / /account /cable /up /ready /*path
    /projects /projects/new /projects/:id /projects/:id/edit
    /memberships /memberships/:id /changes /changes/:change_id/undo
    /users /users/:user_id/deactivation /users/:user_id/memberships /users/:user_id/ownership
    /session /session/new /auth/oidc/callback /auth/oidc/initiate /auth/failure
    /passwords /passwords/new /passwords/:token /passwords/:token/edit /passwords/*token
    /hooks/*token
    /scim/v2/Users /scim/v2/Users/:id /scim/v2/Users(/:id) /scim/v2/ServiceProviderConfig /scim/v2/Groups
    /scim/v2(/*path)
    /recede_historical_location /resume_historical_location /refresh_historical_location
  ]

  # Those of them that nobody opens without a session.
  OF_SOMEBODY = %w[
    / /account /*path /projects /projects/new /projects/:id /projects/:id/edit
    /memberships /memberships/:id /changes /changes/:change_id/undo
    /users /users/:user_id/deactivation /users/:user_id/memberships /users/:user_id/ownership
  ]

  # Nobody changes their own place.
  NOT_FOR_ME = %w[ /projects/:project_id/users/:id /projects/:project_id/users/:user_id/admin ]

  # They have no row. postie looks for them in the draft of the connection.
  PARTS_OF_A_DRAFT = { "steps" => "s1", "cases" => "c1", "rules" => "c1-0" }

  # What the forms send, all of it at once, so that each address does what it is for.
  FORM = {
    source: { name: "new source", kind: "github", signature_check: "github", signing_secret: "0123456789abcdef0123" },
    destination: { name: "new destination", url: "http://127.0.0.1:9/b", webhook_url: "http://127.0.0.1:9/b" },
    paste: { text: "{}" },
    user: { email_address: "new@example.com" },
    failed_until: "2027-01-01T00:00:00Z",
    keep: "day",
    kind: "slack",
    type: "filter",
    place: "top",
    route: "s1",
    owner: "c1",
    path: "body.id",
    value: "7",
    part: { t: "value", value: { path: "body.id", fns: [] } }.to_json
  }

  # As Turbo asks after a form, so that also those answers are looked at.
  ACCEPT = { "Accept" => "text/vnd.turbo-stream.html, text/html" }

  # As in production, where an error has a page of its own.
  ERRORS = { "action_dispatch.show_exceptions" => :all, "action_dispatch.show_detailed_exceptions" => false }

  # These are new in each answer, or follow from the page.
  NEW_EACH_TIME = %w[ x-request-id x-runtime set-cookie content-security-policy etag content-length ]

  setup do
    @errors = Rails.application.env_config.slice(*ERRORS.keys)
    Rails.application.env_config.merge! ERRORS

    freeze_time
    events(:push).destroy
    things_with MINE, "familiar"
    things_with THEIRS, "foreign"
    @rows_of_theirs = rows_of_theirs
    sign_in_as User.find(MINE)
  end

  teardown { Rails.application.env_config.merge! @errors }

  test "every address is of a project, or is known to be of none" do
    paths = Rails.application.routes.routes.map { |route| path_of(route) }

    assert_equal OF_NO_PROJECT.sort, paths.uniq.reject { |path| path.start_with?("/projects/:project_id") }.sort
  end

  test "an address of a project that I am not in answers as one that is nowhere" do
    nowhere = answer("get", "/nowhere")

    addresses.each do |verb, path|
      assert_equal nowhere, answer(verb, filled(path, THEIRS)), "#{verb} #{path}"
    end
  end

  test "a thing of another project in an address is as unknown as one that is nowhere, also below one of mine" do
    addresses.each do |verb, path|
      each_alone_and_all_of(kinds_in(path)).each do |kinds|
        theirs, nowhere = answers_with(verb, path) { |id| { ids: kinds.index_with(id) } }

        assert_response :not_found, "#{verb} #{path}"
        assert_equal nowhere, theirs, "#{verb} #{path} with those of #{kinds.to_sentence}"
      end
    end
  end

  test "so is one in a form or a filter" do
    addresses.each do |verb, path|
      choices_of_names(verb).each do |names|
        theirs, nowhere = answers_with(verb, path) { |id| { params: params_with(id, names) } }

        assert_equal nowhere, theirs, "#{verb} #{path}"
      end
    end
  end

  test "each address is there for somebody who is in the project" do
    addresses.each do |verb, path|
      answer verb, filled(path, MINE)

      assert_equal path.in?(NOT_FOR_ME), response.not_found?, "#{verb} #{path}"
    end
  end

  test "somebody who is in no project gets the same page at every address, and it names nobody else and no project" do
    sign_in_as User.create!(email_address: "stranger@example.com")
    waiting = answer("get", "/").sub(/\A200/, "")
    assert_select "h1", "Waiting for access"
    assert_select "p", /You are signed in as stranger@example\.com\./
    assert_no_match(/familiar|foreign|#{projects(:main).name}|#{users(:one).email_address}/, waiting)

    [ *addresses, *addresses_of(OF_SOMEBODY) ].each do |verb, path|
      status = verb == "get" ? 200 : 403
      assert_equal "#{status}#{waiting}", answer(verb, filled(path, MINE)), "#{verb} #{path}"
    end
  end

  test "whoever is no admin changes no user, no place in a project, and no project" do
    other = User.create!(email_address: "colleague@example.com", projects: [ Project.find(MINE) ])
    ids = { "users" => other.id, "memberships" => other.memberships.sole.id }
    params = { **FORM, ids: [ 0 ], project: { name: "new project" }, project_id: THEIRS }
    Membership.where(user_id: MINE, project_id: MINE).update_all(admin: false)
    was = people_and_projects

    [ *addresses, *addresses_of(OF_SOMEBODY) ].reject { |verb, _| verb == "get" }.each do |verb, path|
      ActiveRecord::Base.transaction(requires_new: true) do
        without_sso { process verb, filled(path, MINE, ids), params:, headers: ACCEPT }
        assert_equal was, people_and_projects, "#{verb} #{path}"
        raise ActiveRecord::Rollback
      end
    end
  end

  test "each answer in a project is the same without all others, also on the way through a first run" do
    projects = [ MINE, *projects_of_a_first_run ]
    receive_event Source.find(MINE), what: "newest familiar event"
    everything_happens_to Source.find(THEIRS)
    Draft.create!(project_id: projects.last, user_id: MINE, kind: "http", transform: posting("Half a message"))
    @rows_of_theirs = rows_of_theirs

    projects.each do |id|
      with_others = answers_in(id)
      answers_alone_in(id).each { |address, alone| assert_equal alone, with_others[address], "#{address} in #{id}" }
    end
  end

  private
    def path_of(route)
      route.path.spec.to_s.delete_suffix("(.:format)")
    end

    # Of every project.
    def addresses
      addresses_of(Rails.application.routes.routes.map { |route| path_of(route) }.grep(%r{\A/projects/:project_id}))
    end

    # Rails has two routes for an update, and both lead to one action.
    def addresses_of(paths)
      routes = Rails.application.routes.routes.select { |route| path_of(route).in?(paths) }
      routes.uniq { |route| [ path_of(route), route.defaults ] }.map { |route| [ route.verb.downcase, path_of(route) ] }
    end

    # As in "/projects/8000001/sources/8000001".
    def filled(path, project_id, ids = {})
      known = { **PARTS_OF_A_DRAFT, **ids }
      path.sub(":project_id", project_id.to_s).gsub(%r{/(\w+)/:\w+}) { "/#{$1}/#{known.fetch($1, MINE)}" }
    end

    def kinds_in(path)
      path.scan(%r{/(\w+)/:}).flatten - [ "projects", *PARTS_OF_A_DRAFT.keys ]
    end

    # As in [ [ "sources" ], [ "refused_requests" ], [ "sources", "refused_requests" ] ].
    def each_alone_and_all_of(kinds)
      [ *kinds.map { |kind| [ kind ] }, *([ kinds ] if kinds.many?) ]
    end

    # All that a person gets to know from it. No request changes a row of theirs, or makes one that names it. No page
    # listens to anything but LiveChannel, which asks who somebody is. An error would hide what the page shows.
    def answer(verb, address, params = {})
      ActiveRecord::Base.transaction(requires_new: true) do
        without_sso { process verb, address, params: { **FORM, ids: [ 0 ], **params }, headers: ACCEPT }
        assert_not_includes [ 400, 500 ], response.status, "#{verb} #{address}"
        assert_equal @rows_of_theirs, rows_of_theirs, "#{verb} #{address}"
        response.body.scan(/<turbo-cable-stream-source[^>]*>/) { |tag| assert_match 'channel="LiveChannel"', tag }
        raise ActiveRecord::Rollback
      end
      said = [
        response.status,
        response.headers.to_h.except(*NEW_EACH_TIME),
        flash.to_h,
        page_without_my_list
      ]
      cookies.delete Rails.application.config.session_options[:key]

      said.join("\n")
    end

    # The list of my projects says of each what failed there.
    def page_without_my_list
      response.body.gsub(/nonce="[^"]*"/, "").gsub(%r{<span class="project-failed">.*?</span>}, "")
    end

    # The block gives an id its place in the request.
    def answers_with(verb, path)
      [ THEIRS, NOWHERE ].map do |id|
        place = { ids: {}, params: {}, **yield(id) }
        answer(verb, filled(path, MINE, place[:ids]), place[:params]).gsub(id.to_s, "ID")
      end
    end

    # Of the full project also what its own ids give, such as the page to send its events again.
    def answers_in(project_id)
      own = addresses.select { |_, path| project_id == MINE || kinds_in(path).none? }
      own << [ "get", account_path ] # which is around the project that I looked at last
      cookies[:project_id] = project_id

      own.flat_map { |verb, path|
        choices = [ {}, *(choices_of_names(verb).map { |names| params_with(MINE, names) } if project_id == MINE) ]
        choices.map.with_index do |params, choice|
          [ "#{verb} #{path} #{choice}", answer(verb, filled(path, project_id), params) ]
        end
      }.to_h
    end

    def answers_alone_in(project_id)
      answers, rows = nil, @rows_of_theirs

      ActiveRecord::Base.transaction(requires_new: true) do
        [ Draft, Source, Destination, Change ].each { |kind| kind.where.not(project_id:).delete_all }
        User.where.not(id: Membership.where(project_id:).select(:user_id)).delete_all
        @rows_of_theirs = rows_of_theirs
        answers = answers_in(project_id)
        raise ActiveRecord::Rollback
      end
      @rows_of_theirs = rows
      answers
    end

    # Each word by which a controller can read something, a new one too. Those of a form that has a sense are in FORM.
    def names
      @names ||= begin
        controllers = Rails.root.glob("app/controllers/**/*.rb").map(&:read).join
        words = controllers.scan(/(?<=:)[a-z_]+\b|\b[a-z_]+(?=: )|\b(?:[a-z]+_)*ids?\b/).uniq
        words - [ "format", "draft", *FORM.keys.map(&:to_s) ]
      end
    end

    # What somebody filters by a source hides what the filter of a cause gives, and "all" hides the ids of events.
    def choices_of_names(verb)
      if verb == "get"
        [ names - [ "all" ], names - [ "source_id" ], names - [ "cause_id" ] ]
      else
        [ names ]
      end
    end

    def params_with(id, names)
      ids = names.to_h { |name| [ name.to_sym, name.end_with?("ids") ? [ id ] : id ] }
      { **ids, draft: ids }
    end

    def people_and_projects
      [ User, Membership, Project ].map { |kind| kind.order(:id).map(&:attributes) }
    end

    # Each row that is of their project or that names something of it.
    def rows_of_theirs
      database = ApplicationRecord.connection

      database.tables.to_h do |table|
        ids = database.columns(table).map(&:name).grep(/\A(id|\w+_id)\z/)
        rows = database.select_all("SELECT * FROM #{table} WHERE #{THEIRS} IN (#{ids.join(", ")})") if ids.any?
        [ table, rows.to_a ]
      end
    end

    # Its connection leads to a chat, whose message can mention somebody, and has a route with a case and a rule.
    def things_with(id, word)
      user = User.create!(id:, email_address: "#{word}@example.com")
      project = Project.create!(id:, name: "#{word} project")
      project.memberships.create!(user:, admin: true)

      Current.set(actor: user) do
        Source.create!(project:, name: "#{word} and quiet", kind: "generic")
        source = Source.create!(id:, project:, name: "#{word} source", kind: "github")
        Destination::Http.create!(id:, project:, name: "#{word} destination", url: "http://127.0.0.1:9/")
        chat = Destination::Slack.create!(project:, name: "#{word} chat", webhook_url: "http://127.0.0.1:9/a")
        connection = Connection.create!(id:, source:, destination: chat, transform: flow_with_a_route)
        cause = Cause.create!(id:, project:, destination: chat, reason: :setup, since: 1.minute.ago)
        event = receive_event(source, id:, what: "#{word} event", body: %({"id":"7"}))
        delivery = event.deliveries.create!(id:, connection:, cause:, status: "failed")

        delivery.attempts.create!(sent_at: Time.current, duration: 81, request_body: "{}", response_code: 404)
        lose(connection, "body.#{word}", id:)
        source.retired_credentials.create!(id:, token: word, works_until: 1.day.from_now)
        source.last_change.update_columns(id:)
        connection.versions.update_all(id:)
        refused_request_of(source, id:, word:)
      end
    end

    def flow_with_a_route
      a_case = { "id" => "c1", "label" => "Seven", "match" => "all", "rules" => [ rule("body.id", "is", "7") ] }
      route = { "id" => "s1", "type" => "route", "otherwise" => [ send_step("s3", words("Another")) ] }
      { "steps" => [ { **route, "cases" => [ { **a_case, "steps" => [ send_step("s2", words("Seven")) ] } ] } ] }
    end

    def refused_request_of(source, id:, word:)
      source.refused_requests.create!(
        id:,
        status: 401,
        reason: word,
        passes: false,
        size: word.bytesize,
        request_method: "POST",
        query_string: "",
        headers: {},
        body: word
      )
    end

    # One project for each step: nothing, a source, its first event, a place for it, and a connection.
    def projects_of_a_first_run
      Array.new(5) do |steps|
        project = Project.create!(name: "Step #{steps}", users: [ User.find(MINE) ])
        source = Source.create!(project:, name: "first source", kind: "generic") if steps > 0
        receive_event(source, what: "first event") if steps > 1
        destination = Destination::Http.create!(project:, name: "first", url: "http://127.0.0.1:9/") if steps > 2
        Connection.create!(source:, destination:, transform: posting("Hello")) if steps > 3
        project.id
      end
    end

    # The wire and the navigation speak of all of it.
    def everything_happens_to(source)
      names = %w[ arrived paused resumed down ]
      arrived, paused, resumed, down = names.map { |name| connect(source, "foreign #{name}") }
      paused.pause
      resumed.pause
      resumed.resume
      down.destination.update_columns(health: "down", failing_since: 1.hour.ago)
      source.update_columns(created_at: 1.year.ago)

      receive_event(source, { arrived => :delivered }, at: 2.hours.ago)
      failed = receive_event(source, { arrived => :failed }).deliveries.sole
      failed.update!(status: "delivered", delivered_at: Time.current)
      waiting = { paused => :queued, down => :retrying, resumed => :retrying }
      receive_event(source, waiting, what: "newest foreign event")
    end
end
