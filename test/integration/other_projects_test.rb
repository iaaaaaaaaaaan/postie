require "test_helper"
require_relative "../test_helpers/delivery_test_helper"

# Somebody who is in one project opens every address that a project has.
class OtherProjectsTest < ActionDispatch::IntegrationTest
  include DeliveryTestHelper

  # These addresses of one project still know the things of another. Each line that goes is one leak less.
  LEAKS = <<~ADDRESSES
    delete /users/:user_id/deactivation
    get /
    get /changes
    get /events/:event_id/body
    get /events/:id
    get /users
    post /causes/:cause_id/check
    post /causes/:cause_id/dismissal
    post /changes/:change_id/undo
    post /deliveries/:delivery_id/dismissal
    post /events/:event_id/release
    post /users/:user_id/deactivation
  ADDRESSES

  # As in production, where an error has a page of its own.
  ANSWERS = { "action_dispatch.show_exceptions" => :all, "action_dispatch.show_detailed_exceptions" => false }

  setup do
    @answers = Rails.application.env_config.slice(*ANSWERS.keys)
    Rails.application.env_config.merge! ANSWERS

    @theirs = things_in(projects(:main), "secret")
    @mine = Project.create!(name: "Mine")
    @me = User.create!(email_address: "me@example.com", projects: [ @mine ])
    sign_in_as @me
  end

  teardown { Rails.application.env_config.merge! @answers }

  test "no address of a project is there for somebody who is not in it" do
    get "/nowhere"
    nowhere = response.body

    addresses.each do |verb, path|
      process verb, filled(path, @theirs)

      assert_response :not_found, "#{verb} #{path}"
      assert_equal nowhere, response.body, "#{verb} #{path}"
    end
  end

  test "no address of my project knows the things of another" do
    leaks = addresses.select { |verb, path| leaks?(verb, path) }
    lines = leaks.map { |verb, path| "#{verb} #{path.delete_prefix("/projects/:project_id").presence || "/"}\n" }

    assert_equal LEAKS, lines.sort.join
  end

  test "each address is there for somebody who is in the project" do
    sign_in_as users(:one)

    addresses.each do |verb, path|
      undoing_changes { process verb, filled(path, @theirs) }

      assert_not response.not_found?, "#{verb} #{path}"
    end
  end

  test "a connection of my project takes no source, destination or event of another" do
    theirs = { source_id: @theirs["sources"], destination_id: @theirs["destinations"], event_id: @theirs["events"] }

    get new_connection_path(project_id: @mine, **theirs)
    assert_no_secret
    post connections_path(project_id: @mine), params: { draft: theirs }, as: :turbo_stream
    assert_no_secret
    post connection_draft_test_path("new", project_id: @mine), params: { draft: theirs }, as: :turbo_stream
    assert_no_secret

    assert_empty @mine.connections
    assert_equal [ nil, nil, nil ], @mine.drafts.sole.values_at(:source_id, :destination_id, :event_id)
  end

  test "a new source or destination is in my project, also when another has the same" do
    post sources_path(project_id: @mine), params: { source: { name: "secret source", kind: "github" } }
    post destinations_path(project_id: @mine), params: {
      kind: "http",
      destination: { name: "secret destination", url: "http://127.0.0.1:9/", sign_in: "none" }
    }

    assert_equal [ "secret source" ], @mine.sources.map(&:name)
    assert_equal [ "secret destination" ], @mine.destinations.map(&:name)
  end

  test "a new destination leads on to the first connection of my project" do
    Source.create!(project: @mine, name: "own source")
    slack = { name: "own destination", webhook_url: "https://hooks.slack.com/services/T000/B000/own" }
    post destinations_path(project_id: @mine), params: { destination: slack }

    assert_redirected_to new_connection_path(project_id: @mine, destination_id: @mine.destinations.sole)
  end

  test "the pages of my sources, destinations and connections say the same without the other project" do
    freeze_time
    empty = { "projects" => Project.create!(name: "Empty", users: [ @me ]).id }
    full = things_in(@mine, "own")
    Source.create!(project: @mine, name: "a quiet source")
    receive_event(Source.find(@theirs["sources"]), what: "newest secret event")

    with_theirs = [ pages_of(empty), pages_of(full) ]
    [ Source, Destination, Change ].each { |kind| kind.where(project: projects(:main)).delete_all }

    [ pages_of(empty), pages_of(full) ].zip(with_theirs) do |pages, before|
      pages.each { |path, page| assert_equal before[path], page, path }
    end
  end

  test "my project starts as an empty one, whatever another has" do
    get new_source_path(project_id: @mine)
    assert_select "#source_name[value=?]", Source::FIRST_NAME

    get new_destination_path(project_id: @mine)
    assert_select "#destination_name[value=Slack]"

    get connections_path(project_id: @mine)
    assert_select "main p", "First comes a source: what postie listens to."
    assert_select "main p", text: /Earlier ones/, count: 0
  end

  private
    def assert_no_secret
      assert_not_empty response.body
      assert_not_includes response.body, "secret"
    end

    # The pages that are about these things, without the navigation.
    def pages_of(ids)
      paths = addresses.filter_map { |verb, path| path if verb == "get" }

      paths.grep(%r{/(sources|destinations|connections)}).to_h do |path|
        undoing_changes { get filled(path, ids) }
        [ path, css_select("main").to_s.presence || response.body ]
      end
    end

    # With a word in each name, so that a page which shows one tells on itself.
    def things_in(project, word)
      source = Source.create!(project:, name: "#{word} source", kind: "github")
      destination = Destination::Http.create!(project:, name: "#{word} destination", url: "http://127.0.0.1:9/")
      connection = Connection.create!(source:, destination:, transform: posting("Hello"))
      event = receive_event(source, { connection => :failed }, what: "#{word} event")
      delivery = event.deliveries.sole

      {
        "projects" => project.id,
        "sources" => source.id,
        "refused_requests" => refused_request_of(source, word).id,
        "retired_credentials" => source.retired_credentials.create!(token: word, works_until: 1.day.from_now).id,
        "destinations" => destination.id,
        "connections" => connection.id,
        "versions" => connection.versions.first.id,
        "events" => event.id,
        "deliveries" => delivery.id,
        "causes" => delivery.cause_id,
        "changes" => source.last_change.id,
        "users" => User.create!(email_address: "#{word}@example.com", projects: [ project ]).id
      }
    end

    def refused_request_of(source, word)
      source.refused_requests.create!(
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

    def addresses
      routes = Rails.application.routes.routes.reject { |route| route.verb == "PUT" }
      verbs_and_paths = routes.map { |route| [ route.verb.downcase, route.path.spec.to_s.delete_suffix("(.:format)") ] }
      verbs_and_paths.select { |_, path| path.start_with?("/projects/:project_id") }
    end

    # As in "/projects/1/sources/7". What has no row, such as a step of a draft, gets the id 1.
    def filled(path, ids)
      path.gsub(%r{/(\w+)/:\w+}) { "/#{$1}/#{ids.fetch($1, 1)}" }
    end

    # With the id of a thing of theirs, an address has to be unknown. Without one, its page must not show any.
    def leaks?(verb, path)
      undoing_changes { process verb, filled(path, { **@theirs, "projects" => @mine.id }) }

      if path.scan("/:").many?
        !response.not_found?
      else
        assert_not_includes [ 404, 500 ], response.status, "#{verb} #{path}"
        response.body.include?("secret")
      end
    end

    # A notice of the last answer would come with the next page.
    def undoing_changes
      ActiveRecord::Base.transaction do
        yield
        raise ActiveRecord::Rollback
      end
      cookies.delete Rails.application.config.session_options[:key]
    end
end
