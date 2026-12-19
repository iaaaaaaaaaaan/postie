oidc = Rails.configuration.x.oidc

if oidc.issuer
  # The mock identity provider of development serves discovery over http. Production discovers over https only.
  if Rails.env.local? && oidc.issuer.start_with?("http://")
    SWD.url_builder = WebFinger.url_builder = URI::HTTP
  end

  base_url = Rails.configuration.action_mailer.default_url_options
  redirect_uri = ActionDispatch::Http::URL.url_for(**base_url, path: "/auth/oidc/callback")

  Rails.application.config.middleware.use OmniAuth::Builder do
    provider :openid_connect, name: :oidc, issuer: oidc.issuer, discovery: true, pkce: true, scope: %i[ openid email ], response_type: :code,
      client_options: { identifier: oidc.client_id, secret: oidc.client_secret, redirect_uri: }
  end

  # A sign-in holds a web request, and asks the identity provider for up to four answers.
  time_limit = Class.new(Faraday::Middleware) do
    def call(env) = Deadline.enforce(5.seconds) { app.call(env) }
  end
  OpenIDConnect.http_config { |faraday| faraday.use time_limit }

  # SSO refuses a forged Host. Development and test answer on other hosts than the one of their URL options.
  OmniAuth.config.allowed_hosts = [ base_url.fetch(:host) ] unless Rails.env.local?
end

OmniAuth.config.logger = Rails.logger

# OmniAuth raises a failure in development. Every environment sends the user to /auth/failure instead.
OmniAuth.config.failure_raise_out_environments = []
