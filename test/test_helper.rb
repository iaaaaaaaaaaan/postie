ENV["RAILS_ENV"] ||= "test"
require_relative "../config/environment"
require "rails/test_help"
require_relative "test_helpers/session_test_helper"
require_relative "test_helpers/flow_test_helper"
require_relative "test_helpers/setup_watch"

OmniAuth.config.test_mode = true
ActionDispatch::IntegrationTest.register_encoder :scim, param_encoder: :to_json.to_proc, response_parser: JSON.method(:parse)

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

    # In the block, an address of the loopback stands in for the metadata service of a cloud, so that a test that sends
    # there reaches a fake of its own, and never a real service, whatever postie does.
    def metadata_service_at(address = "127.0.0.1", &)
      stub_const(OutboundHttp, :METADATA, [ IPAddr.new(address) ], &)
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
  end
end
