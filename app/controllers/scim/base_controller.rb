# ActionController::API would parse the body before authentication, to log it, and outside rescue_from.
class Scim::BaseController < ActionController::Metal
  ActionController::API.without_modules(:Instrumentation, :ParamsWrapper).each { include it }
  include Rails.application.routes.url_helpers
  include ActionController::HttpAuthentication::Token::ControllerMethods

  LIST_SCHEMA = "urn:ietf:params:scim:api:messages:2.0:ListResponse"
  ERROR_SCHEMA = "urn:ietf:params:scim:api:messages:2.0:Error"
  MAX_COUNT = 100
  # The OFFSET of a page is startIndex - 1, and PostgreSQL takes no OFFSET past the largest bigint, 2**63 - 1.
  MAX_START_INDEX = 2**63

  class Error < StandardError
    attr_reader :status, :scim_type

    def initialize(status, detail, scim_type = nil)
      super(detail)
      @status, @scim_type = status, scim_type
    end
  end

  before_action :authenticate, :name_the_client

  rescue_from(Error) { |error| render_error error.status, error.message, error.scim_type }
  rescue_from(ActionDispatch::Http::Parameters::ParseError, ActionController::BadRequest) { render_error :bad_request, "The body is not JSON, or the request is not UTF-8.", "invalidSyntax" }

  def not_found
    render_error :not_found, "No SCIM resource is at this path."
  end

  private
    def authenticate
      token = Rails.configuration.x.scim.token
      return if token.present? && authenticate_with_http_token { |given| ActiveSupport::SecurityUtils.secure_compare(given, token) }

      headers["WWW-Authenticate"] = "Bearer"
      render_error :unauthorized, "The bearer token is missing or wrong."
    end

    # For the change log. Everyone who has the token can say so, as everyone who has it can change the users.
    def name_the_client
      Current.actor = request.user_agent.to_s.start_with?("Okta") ? "Okta" : "SCIM"
    end

    def start_index
      (query_integer("startIndex") || 1).clamp(1, MAX_START_INDEX)
    end

    def count
      (query_integer("count") || MAX_COUNT).clamp(0, MAX_COUNT)
    end

    def query_integer(name)
      Integer(request.query_parameters[name], 10, exception: false)
    end

    def render_scim(body, **options)
      render json: body, content_type: Mime[:scim], **options
    end

    def render_error(status, detail, scim_type = nil)
      render_scim({ schemas: [ ERROR_SCHEMA ], scimType: scim_type, detail:, status: Rack::Utils.status_code(status).to_s }.compact, status:)
    end
end
