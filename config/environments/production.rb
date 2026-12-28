require "active_support/core_ext/integer/time"

Rails.application.configure do
  # Settings specified here will take precedence over those in config/application.rb.

  # Code is not reloaded between requests.
  config.enable_reloading = false

  # Eager load code on boot for better performance and memory savings (ignored by Rake tasks).
  config.eager_load = true

  # Full error reports are disabled.
  config.consider_all_requests_local = false

  # Turn on fragment caching in view templates.
  config.action_controller.perform_caching = true

  # Cache assets for far-future expiry since they are all digest stamped.
  config.public_file_server.headers = { "cache-control" => "public, max-age=#{1.year.to_i}" }

  # Enable serving of images, stylesheets, and JavaScripts from an asset server.
  # config.asset_host = "http://assets.example.com"

  # Log to STDOUT with the current request id as a default log tag.
  config.log_tags = [ :request_id ]
  config.logger   = ActiveSupport::TaggedLogging.logger(STDOUT)

  # Change to "debug" to log everything (including potentially personally-identifiable information!).
  config.log_level = ENV.fetch("RAILS_LOG_LEVEL", "info")

  # Prevent health checks from clogging up the logs.
  config.silence_healthcheck_path = %r{\A/(up|ready)\z}

  # Don't log any deprecations.
  config.active_support.report_deprecations = false

  # Replace the default in-process memory cache store with a durable alternative.
  config.cache_store = :solid_cache_store

  # Replace the default in-process and non-durable queuing backend for Active Job.
  config.active_job.queue_adapter = :solid_queue
  config.solid_queue.connects_to = { database: { writing: :queue } }

  # Ignore bad email addresses and do not raise email delivery errors.
  # Set this to true and configure the email server for immediate delivery to raise delivery errors.
  # config.action_mailer.raise_delivery_errors = false

  # Set host to be used by links generated in mailer templates.
  config.action_mailer.default_url_options = { host: "example.com" }

  building_image = ENV["SECRET_KEY_BASE_DUMMY"].present?
  unless building_image
    required = %w[
      BASE_URL
      SECRET_KEY_BASE
      ACTIVE_RECORD_ENCRYPTION_PRIMARY_KEY
      ACTIVE_RECORD_ENCRYPTION_DETERMINISTIC_KEY
      ACTIVE_RECORD_ENCRYPTION_KEY_DERIVATION_SALT
    ]
    missing = required.select { |name| ENV[name].blank? }
    raise "postie does not start without #{missing.to_sentence}." if missing.any?

    begin
      base_url = URI(ENV["BASE_URL"])
    rescue URI::InvalidURIError
      base_url = nil
    end
    raise "BASE_URL must be an http or https URL." unless base_url.is_a?(URI::HTTP) && base_url.host.present?

    # The host of a link in a mail never comes from a request, because a visitor can forge it.
    config.action_mailer.default_url_options = { protocol: base_url.scheme, host: base_url.host, port: base_url.port }

    if base_url.scheme == "https"
      # Assume all access to the app is happening through a SSL-terminating reverse proxy. So postie itself never
      # redirects, which would make a loop behind a proxy that does not say https, and lose webhooks.
      config.assume_ssl = true

      # Force all access to the app over SSL, use Strict-Transport-Security, and use secure cookies.
      config.force_ssl = true

      # The domain is not postie's own: a week, as long as a session, and no other name below it.
      config.ssl_options = { hsts: { expires: 1.week, subdomains: false } }
    end
  end

  # Mail is off until SMTP_ADDRESS is set.
  if ENV["SMTP_ADDRESS"].present?
    smtp_port = Integer(ENV["SMTP_PORT"].presence || 587, exception: false) || raise("SMTP_PORT must be a number.")

    config.action_mailer.default_options = { from: ENV["MAILER_FROM_ADDRESS"].presence || raise("SMTP_ADDRESS needs MAILER_FROM_ADDRESS.") }

    # Specify outgoing SMTP server.
    config.action_mailer.smtp_settings = {
      user_name: ENV["SMTP_USERNAME"].presence,
      password: ENV["SMTP_PASSWORD"].presence,
      address: ENV["SMTP_ADDRESS"],
      port: smtp_port,
      domain: config.action_mailer.default_url_options[:host],
      authentication: ENV["SMTP_AUTHENTICATION"].presence,
      tls: smtp_port == 465,
      # Net::SMTP's own default. A server that scans a mail can take far more than Rails' 5 seconds to answer, and it can
      # take the mail after postie has left, so each new try would send one more.
      read_timeout: 60
    }
  else
    config.action_mailer.perform_deliveries = false
  end

  config.active_record.encryption.primary_key = ENV["ACTIVE_RECORD_ENCRYPTION_PRIMARY_KEY"]
  config.active_record.encryption.deterministic_key = ENV["ACTIVE_RECORD_ENCRYPTION_DETERMINISTIC_KEY"]
  config.active_record.encryption.key_derivation_salt = ENV["ACTIVE_RECORD_ENCRYPTION_KEY_DERIVATION_SALT"]

  # Enable locale fallbacks for I18n (makes lookups for any locale fall back to
  # the I18n.default_locale when a translation cannot be found).
  config.i18n.fallbacks = true

  # Do not dump schema after migrations.
  config.active_record.dump_schema_after_migration = false

  # Only use :id for inspections in production.
  config.active_record.attributes_for_inspect = [ :id ]

  # Enable DNS rebinding protection and other `Host` header attacks.
  # config.hosts = [
  #   "example.com",     # Allow requests from example.com
  #   /.*\.example\.com/ # Allow requests from subdomains like `www.example.com`
  # ]
  #
  # Skip DNS rebinding protection for the default health check endpoint.
  # config.host_authorization = { exclude: ->(request) { request.path == "/up" } }
end
