require "json"
require "puma"
require "puma/server"

# An OpenID Connect provider on 127.0.0.1 for the code flow with PKCE. It signs in whoever the test names.
class FakeIdentityProvider
  attr_writer :token_url

  def initialize(issuer:, client_id:, client_secret:)
    @issuer, @client_id, @client_secret = issuer, client_id, client_secret
    @key = OpenSSL::PKey::RSA.generate(2048)
    @codes, @tokens = {}, {}
    @server = Puma::Server.new(method(:answer), nil, log_writer: Puma::LogWriter.null)
    @url = "http://127.0.0.1:#{@server.add_tcp_listener("127.0.0.1", 0).local_address.ip_port}"
    @token_url = "#{@url}/token"
    @server.run
  end

  def stop
    @server.stop(true)
  end

  # Returns the URL that the provider sends the browser back to, after the person signs in at the authorization URL.
  def sign_in(authorization_url, **claims)
    request = Rack::Utils.parse_query(URI(authorization_url).query)
    code = SecureRandom.hex
    @codes[code] = { request:, claims: }

    "#{request.fetch("redirect_uri")}?#{{ code:, state: request.fetch("state") }.to_query}"
  end

  # The discovery document of the issuer, for SWD.cache, with the endpoints of this provider.
  def fetch(*)
    OpenIDConnect::Discovery::Provider::Config::Response.new(
      issuer: @issuer, authorization_endpoint: "#{@url}/authorize", token_endpoint: @token_url, userinfo_endpoint: "#{@url}/userinfo", jwks_uri: "#{@url}/jwks",
      response_types_supported: [ "code" ], subject_types_supported: [ "public" ], id_token_signing_alg_values_supported: [ "RS256" ]
    )
  end

  private
    def answer(env)
      request = Rack::Request.new(env)

      case request.path_info
      when "/jwks" then json keys: [ @key.public_key.to_jwk ]
      when "/token" then token(request)
      when "/userinfo" then json @tokens.fetch(request.get_header("HTTP_AUTHORIZATION").delete_prefix("Bearer "))
      end
    end

    def token(request)
      grant = @codes.delete(request.POST["code"])
      client = Rack::Auth::Basic::Request.new(request.env).credentials&.map { URI.decode_www_form_component(it) }
      challenge = Base64.urlsafe_encode64(Digest::SHA256.digest(request.POST["code_verifier"].to_s), padding: false)

      if grant && client == [ @client_id, @client_secret ] && request.POST["redirect_uri"] == grant[:request]["redirect_uri"] && challenge == grant[:request]["code_challenge"]
        access_token = SecureRandom.hex
        @tokens[access_token] = grant[:claims]
        id_token = JSON::JWT.new(iss: @issuer, aud: @client_id, iat: Time.now.to_i, exp: 5.minutes.from_now.to_i, nonce: grant[:request]["nonce"], **grant[:claims])

        json access_token:, token_type: "Bearer", expires_in: 300, id_token: id_token.sign(@key.to_jwk).to_s
      else
        [ 400, { "content-type" => "application/json" }, [ { error: "invalid_grant" }.to_json ] ]
      end
    end

    def json(body)
      [ 200, { "content-type" => "application/json" }, [ body.to_json ] ]
    end
end
