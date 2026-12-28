require "test_helper"
require_relative "../test_helpers/delivery_test_helper"

# Somebody who is in one project opens every address that a project has.
class OtherProjectsTest < ActionDispatch::IntegrationTest
  include DeliveryTestHelper

  # These addresses of one project still know the things of another. Each line that goes is one leak less.
  LEAKS = <<~ADDRESSES
    delete /connections/:connection_id/draft
    delete /connections/:connection_id/draft/cases/:id
    delete /connections/:connection_id/draft/rules/:id
    delete /connections/:connection_id/draft/steps/:id
    delete /connections/:connection_id/pause
    delete /connections/:id
    delete /destinations/:id
    delete /sources/:id
    delete /sources/:source_id/retired_credentials/:id
    delete /users/:user_id/deactivation
    get /
    get /changes
    get /connections
    get /connections/:connection_id/draft/branch
    get /connections/:connection_id/draft/cases/new
    get /connections/:connection_id/draft/fields
    get /connections/:connection_id/draft/mention
    get /connections/:connection_id/draft/pill
    get /connections/:id/edit
    get /connections/new
    get /destinations
    get /destinations/:id/edit
    get /events/:event_id/body
    get /events/:id
    get /sources
    get /sources/:id
    get /sources/:id/edit
    get /sources/:source_id/refused_requests
    get /sources/:source_id/refused_requests/:id
    get /sources/:source_id/refused_requests/:refused_request_id/body
    get /users
    patch /connections/:connection_id/draft
    patch /connections/:connection_id/draft/rules/:id
    patch /connections/:connection_id/draft/versions/:id
    patch /connections/:id
    patch /destinations/:destination_id/signing_secret
    patch /destinations/:id
    patch /sources/:id
    patch /sources/:source_id/kind
    patch /sources/:source_id/signature_check
    patch /sources/:source_id/signing_secret
    patch /sources/:source_id/token
    post /causes/:cause_id/check
    post /causes/:cause_id/dismissal
    post /changes/:change_id/undo
    post /connections/:connection_id/draft/cases
    post /connections/:connection_id/draft/return
    post /connections/:connection_id/draft/rules
    post /connections/:connection_id/draft/steps
    post /connections/:connection_id/draft/test
    post /connections/:connection_id/pause
    post /deliveries/:delivery_id/dismissal
    post /events/:event_id/release
    post /sources/:source_id/admission
    post /sources/:source_id/pastes
    post /sources/:source_id/samples
    post /sources/:source_id/signing_secret
    post /users/:user_id/deactivation
  ADDRESSES

  # As in production, where an error has a page of its own.
  ANSWERS = { "action_dispatch.show_exceptions" => :all, "action_dispatch.show_detailed_exceptions" => false }

  setup do
    @answers = Rails.application.env_config.slice(*ANSWERS.keys)
    Rails.application.env_config.merge! ANSWERS

    @theirs = things_of_another_project
    @mine = Project.create!(name: "Mine")
    sign_in_as User.create!(email_address: "me@example.com", projects: [ @mine ])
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

  private
    # A page that shows a name with "secret" in it tells on itself.
    def things_of_another_project
      source = Source.create!(name: "secret source", kind: "github")
      destination = Destination::Http.create!(name: "secret destination", url: "http://127.0.0.1:9/")
      connection = Connection.create!(source:, destination:, transform: posting("Hello"))
      event = receive_event(source, { connection => :failed }, what: "secret event")
      delivery = event.deliveries.sole

      {
        "projects" => source.project_id,
        "sources" => source.id,
        "refused_requests" => refused_request_of(source).id,
        "retired_credentials" => source.retired_credentials.create!(token: "old", works_until: 1.day.from_now).id,
        "destinations" => destination.id,
        "connections" => connection.id,
        "versions" => connection.versions.first.id,
        "events" => event.id,
        "deliveries" => delivery.id,
        "causes" => delivery.cause_id,
        "changes" => source.last_change.id,
        "users" => User.create!(email_address: "secret@example.com", projects: [ source.project ]).id
      }
    end

    def refused_request_of(source)
      source.refused_requests.create!(
        status: 401,
        reason: "secret",
        passes: false,
        size: 6,
        request_method: "POST",
        query_string: "",
        headers: {},
        body: "secret"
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
