require_relative "boot"

require "rails/all"
require_relative "../lib/middleware/body_limit"
require_relative "../lib/middleware/mail_ingress"
require_relative "../lib/middleware/unlogged_request"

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

    # Routes ignore a repeated slash, so these do too. postie reads the body of a webhook, of SCIM and of a mail itself.
    UNLOGGED_PATHS = %r{\A/+(hooks|scim|rails/+action_mailbox)/}
    # A password link has a token and takes a password, and a paste is a webhook that a person brings, with the URL of the
    # source. Rails logs the URL before a filter can read the names in it, and quotes a form that it cannot read.
    UNLOGGED_FORM_PATHS = %r{\A/+(passwords/|sources/+[^/]+/+pastes\b)}
    config.middleware.insert_before Rails::Rack::Logger, Rails::Rack::SilenceRequest, path: UNLOGGED_PATHS
    config.middleware.insert_before Rails::Rack::Logger, UnloggedRequest, path: UNLOGGED_FORM_PATHS
    config.middleware.insert_before Rack::Runtime, MailIngress # so before everything that reads a body, or says how long one can be
    config.middleware.insert_before Rack::MethodOverride, BodyLimit

    # UiFormBuilder marks invalid fields itself.
    config.action_view.field_error_proc = proc { |html_tag| html_tag }

    # What takes the mail for the domain, and gives it to postie. Without it, no source gets mail.
    if ENV["INBOUND_MAIL_INGRESS"]
      config.action_mailbox.ingress = ENV["INBOUND_MAIL_INGRESS"].to_sym
      config.x.inbound_mail.domain = ENV.fetch("INBOUND_MAIL_DOMAIN").downcase
    end

    if ENV["OIDC_ISSUER"]
      config.x.oidc.issuer = ENV["OIDC_ISSUER"]
      config.x.oidc.client_id = ENV.fetch("OIDC_CLIENT_ID")
    end
  end
end
