require_relative "boot"

require "rails"
# Pick the frameworks you want:
require "active_model/railtie"
require "active_job/railtie"
require "active_record/railtie"
# require "active_storage/engine"
require "action_controller/railtie"
require "action_mailer/railtie"
# require "action_mailbox/engine"
# require "action_text/engine"
require "action_view/railtie"
require "action_cable/engine"
require "rails/test_unit/railtie"
require_relative "../lib/middleware/body_limit"

# Require the gems listed in Gemfile, including any gems
# you've limited to :test, :development, or :production.
Bundler.require(*Rails.groups)

module Postie
  class Application < Rails::Application
    # Initialize configuration defaults for originally generated Rails version.
    config.load_defaults 8.1

    # Please, add to the `ignore` list any other `lib` subdirectories that do
    # not contain `.rb` files, or that should not be reloaded or eager loaded.
    # Common ones are `templates`, `generators`, or `middleware`, for example.
    config.autoload_lib(ignore: %w[assets middleware tasks])

    # Configuration for the application, engines, and railties goes here.
    #
    # These settings can be overridden in specific environments using the files
    # in config/environments, which are processed later.
    #
    # config.time_zone = "Central Time (US & Canada)"
    # config.eager_load_paths << Rails.root.join("extras")

    config.action_mailer.default_options = { from: "postie@example.com" }

    # At the level debug, Rails logs all of a mail, and one of postie can have a link that sets a password.
    config.action_mailer.logger = nil

    # Routes ignore a repeated slash, so this does too.
    UNLOGGED_PATHS = %r{\A/+(hooks|passwords|scim)/}
    config.middleware.insert_before Rails::Rack::Logger, Rails::Rack::SilenceRequest, path: UNLOGGED_PATHS
    config.middleware.insert_before Rack::MethodOverride, BodyLimit

    # UiFormBuilder marks invalid fields itself.
    config.action_view.field_error_proc = proc { |html_tag| html_tag }

    # A stop waits this long for messages on their way, see Destination::OverHttp::TIMEOUTS. Docker has to wait longer.
    config.solid_queue.shutdown_timeout = 15.seconds

    days = ENV["EVENT_RETENTION_DAYS"].presence || "30"
    unless days.match?(/\A[1-9]\d*\z/)
      raise "EVENT_RETENTION_DAYS must be a whole number, 1 or more."
    end
    config.x.event_retention = days.to_i.days

    if ENV["OIDC_ISSUER"].present?
      config.x.oidc.issuer = ENV["OIDC_ISSUER"]
      config.x.oidc.client_id = ENV["OIDC_CLIENT_ID"].presence || raise("OIDC_ISSUER needs OIDC_CLIENT_ID.")
      config.x.oidc.client_secret = ENV["OIDC_CLIENT_SECRET"].presence || raise("OIDC_ISSUER needs OIDC_CLIENT_SECRET.")
    end

    config.x.scim.token = ENV["SCIM_TOKEN"].presence
  end
end
