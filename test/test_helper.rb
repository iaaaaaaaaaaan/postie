ENV["RAILS_ENV"] ||= "test"
require_relative "../config/environment"
require "rails/test_help"
require_relative "test_helpers/session_test_helper"
require_relative "test_helpers/flow_test_helper"
require_relative "test_helpers/setup_watch"
require_relative "test_helpers/fake_metadata_service"

# Rails draws the routes when a test first needs them, and those of SSO only while it is on, so without_sso must not come first.
Rails.application.reload_routes_unless_loaded

OmniAuth.config.test_mode = true
ActionDispatch::IntegrationTest.register_encoder :scim, param_encoder: :to_json.to_proc, response_parser: JSON.method(:parse)

# What a test makes is in the project of the fixtures, unless the test says another. A request has a project, and gets no
# help from here when postie forgets it.
[ Source, Destination ].each do |kind|
  kind.before_validation -> { self.project ||= Project.find_by(name: "Main") }, on: :create, unless: -> { Current.project }
end

# So are the paths that it names.
class ActionDispatch::IntegrationTest
  setup { self.default_url_options = { path_params: { project_id: projects(:main).id } } }
end

module ActiveSupport
  class TestCase
    include FlowTestHelper
    extend FlowTestHelper

    # Run tests in parallel with specified workers
    parallelize(workers: :number_of_processors)

    # Setup all fixtures in test/fixtures/*.yml for all tests in alphabetical order.
    fixtures :all

    setup { Rails.cache.clear }

    # Add more helper methods to be used by all tests here...
    def without_mail
      ActionMailer::Base.perform_deliveries = false
      yield
    ensure
      ActionMailer::Base.perform_deliveries = true
    end

    # As when a person deleted them, and nobody took that back.
    def delete_for_good(*things)
      things.each do |thing|
        thing.delete_later
        thing.destroy!
      end
    end

    # In the block, SSO is off, as when OIDC_ISSUER is not set.
    def without_sso(&) = Rails.configuration.x.oidc.with(issuer: nil, &)

    # In the block, SCIM is on, as when SCIM_TOKEN is set.
    def with_scim(&)
      Rails.configuration.x.scim.with(token: "a-scim-token", &)
    end

    # In the block, Rails checks the token and the Origin of a form, as in production.
    def with_forgery_protection(&) = ActionController::Base.with(allow_forgery_protection: true, &)

    # In the block, postie takes 127.0.0.1 for the address of a metadata service, and a fake stands in for the service
    # there. A test that sends to it reaches the fake, and never a real service, whatever postie does.
    def metadata_service
      service = FakeMetadataService.new
      stub_const(OutboundHttp, :METADATA, [ IPAddr.new("127.0.0.1") ]) { yield service }
    ensure
      service&.stop
    end

    def capture_log
      log = StringIO.new
      logger = ActiveSupport::Logger.new(log)
      Rails.logger.broadcast_to(logger)
      yield
      log.string
    ensure
      Rails.logger.stop_broadcasting_to(logger)
    end

    # How many times the block parses this JSON text.
    def parses_of(json)
      parse, parses = ::JSON.method(:parse), 0
      ::JSON.define_singleton_method(:parse) do |source, *rest, **options|
        parses += 1 if source == json
        parse.call(source, *rest, **options)
      end
      yield
      parses
    ensure
      ::JSON.define_singleton_method(:parse, parse)
    end

    # How many queries the block sends, but for those of the schema, which Rails' own query assertions leave out too. The
    # reaper of the pool sends those when it connects, from a thread of its own and at any moment.
    def queries_of(&)
      queries = 0
      ActiveSupport::Notifications.subscribed(->(*, payload) { queries += 1 unless payload[:name] == "SCHEMA" }, "sql.active_record", &)
      queries
    end

    # The first query has the number 0.
    def before_query(number, action, &)
      as_starts("sql.active_record", ->(payload) { action.call if payload[:name] != "SCHEMA" && (number -= 1) == -1 }, &)
    end

    def as_starts(event, action)
      listener = Object.new
      listener.define_singleton_method(:start) { |_name, _id, payload| action.call(payload) }
      listener.define_singleton_method(:finish) { |*| }
      subscriber = ActiveSupport::Notifications.subscribe(event, listener)
      yield
    ensure
      ActiveSupport::Notifications.unsubscribe(subscriber)
    end
  end
end
