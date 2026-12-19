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

  # Store uploaded files on the local file system (see config/storage.yml for options).
  config.active_storage.service = :local

  # Assume all access to the app is happening through a SSL-terminating reverse proxy.
  # config.assume_ssl = true

  # Force all access to the app over SSL, use Strict-Transport-Security, and use secure cookies.
  # config.force_ssl = true

  # Skip http-to-https redirect for the default health check endpoint.
  # config.ssl_options = { redirect: { exclude: ->(request) { request.path == "/up" } } }

  # Log to STDOUT with the current request id as a default log tag.
  config.log_tags = [ :request_id ]
  config.logger   = ActiveSupport::TaggedLogging.logger(STDOUT)

  # Change to "debug" to log everything (including potentially personally-identifiable information!).
  config.log_level = ENV.fetch("RAILS_LOG_LEVEL", "info")

  # Prevent health checks from clogging up the logs.
  config.silence_healthcheck_path = "/up"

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

  building_image = ENV["SECRET_KEY_BASE_DUMMY"]
  unless building_image
    base_url = URI(ENV.fetch("BASE_URL"))
    raise "BASE_URL must be an http or https URL." unless base_url.is_a?(URI::HTTP) && base_url.host.present?

    # The host of a link in a mail never comes from a request, because a visitor can forge it.
    config.action_mailer.default_url_options = { protocol: base_url.scheme, host: base_url.host, port: base_url.port }
  end

  # Mail is off until SMTP_ADDRESS is set.
  if ENV["SMTP_ADDRESS"]
    smtp_port = Integer(ENV.fetch("SMTP_PORT", 587))

    config.action_mailer.default_options = { from: ENV.fetch("MAILER_FROM_ADDRESS") }

    # Specify outgoing SMTP server. Remember to add smtp/* credentials via bin/rails credentials:edit.
    config.action_mailer.smtp_settings = {
      user_name: Rails.application.credentials.dig(:smtp, :user_name),
      password: Rails.application.credentials.dig(:smtp, :password),
      address: ENV["SMTP_ADDRESS"],
      port: smtp_port,
      domain: config.action_mailer.default_url_options[:host],
      authentication: ENV["SMTP_AUTHENTICATION"],
      tls: smtp_port == 465,
      # A server that scans a mail can need more than the default 5 seconds. Then postie would send it again.
      read_timeout: 30
    }
  else
    config.action_mailer.perform_deliveries = false
  end

  if config.action_mailbox.ingress
    secret =
      case config.action_mailbox.ingress
      when :relay, :postmark, :sendgrid then :ingress_password
      when :mailgun then :mailgun_signing_key
      when :mandrill then :mandrill_api_key
      else raise "INBOUND_MAIL_INGRESS must be relay, mailgun, mandrill, postmark, or sendgrid."
      end
    raise "INBOUND_MAIL_INGRESS needs action_mailbox.#{secret} in the credentials." if Rails.application.credentials.dig(:action_mailbox, secret).blank?
  end

  config.x.oidc.client_secret = Rails.application.credentials.oidc!.client_secret! if config.x.oidc.issuer
  config.x.scim.token = Rails.application.credentials.dig(:scim, :token)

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
