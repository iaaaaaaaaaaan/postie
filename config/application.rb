require_relative "boot"

require "rails/all"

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
    config.autoload_lib(ignore: %w[assets tasks])

    # Configuration for the application, engines, and railties goes here.
    #
    # These settings can be overridden in specific environments using the files
    # in config/environments, which are processed later.
    #
    # config.time_zone = "Central Time (US & Canada)"
    # config.eager_load_paths << Rails.root.join("extras")

    config.action_mailer.default_options = { from: "postie@example.com" }

    # Routes ignore a repeated slash, so this does too.
    SECRET_TOKEN_PATHS = %r{\A/+(hooks|passwords)/}
    config.middleware.insert_before Rails::Rack::Logger, Rails::Rack::SilenceRequest, path: SECRET_TOKEN_PATHS

    # UiFormBuilder marks invalid fields itself.
    config.action_view.field_error_proc = proc { |html_tag| html_tag }

    # Users sign in with one OpenID Connect provider when OIDC_ISSUER is set. Docker Compose passes an unset variable as an empty one.
    env = ENV.to_h.compact_blank
    if env["OIDC_ISSUER"]
      config.x.oidc.issuer = env["OIDC_ISSUER"]
      config.x.oidc.client_id = env.fetch("OIDC_CLIENT_ID")
      config.x.oidc.client_secret = env.fetch("OIDC_CLIENT_SECRET")
    end
  end
end
