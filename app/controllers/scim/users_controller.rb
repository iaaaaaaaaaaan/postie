# Okta provisions users here with SCIM 2.0 (RFC 7644). It creates users, changes their email addresses, and deactivates
# and reactivates them. postie deletes no users, so it never reuses an id.
#
# ActionController::API would parse the body before authentication, to log it, and outside rescue_from.
class Scim::UsersController < ActionController::Metal
  ActionController::API.without_modules(:Instrumentation, :ParamsWrapper).each { include it }
  include Rails.application.routes.url_helpers
  include ActionController::HttpAuthentication::Token::ControllerMethods

  USER_SCHEMA = "urn:ietf:params:scim:schemas:core:2.0:User"
  LIST_SCHEMA = "urn:ietf:params:scim:api:messages:2.0:ListResponse"
  ERROR_SCHEMA = "urn:ietf:params:scim:api:messages:2.0:Error"
  MAX_COUNT = 100

  class Error < StandardError
    attr_reader :status, :scim_type

    def initialize(status, detail, scim_type = nil)
      super(detail)
      @status, @scim_type = status, scim_type
    end
  end

  before_action :authenticate

  rescue_from(Error) { |error| render_error error.status, error.message, error.scim_type }
  rescue_from(ActionDispatch::Http::Parameters::ParseError, ActionController::BadRequest) { render_error :bad_request, "The body is not JSON, or the request is not UTF-8.", "invalidSyntax" }
  rescue_from(ActiveRecord::RecordNotFound) { render_error :not_found, "No user has this id." }
  # Only the database sees two requests that create the same user at once.
  rescue_from(ActiveRecord::RecordNotUnique) { render_taken }
  rescue_from ActiveRecord::RecordInvalid do |invalid|
    if invalid.record.errors.of_kind?(:email_address, :taken)
      render_taken
    else
      render_error :bad_request, "userName must be an email address.", "invalidValue"
    end
  end

  def index
    users = User.where(filter).order(:id)
    start_index = [ query_integer("startIndex") || 1, 1 ].max
    count = (query_integer("count") || MAX_COUNT).clamp(0, MAX_COUNT)
    page = users.offset(start_index - 1).limit(count).to_a

    render_scim({ schemas: [ LIST_SCHEMA ], totalResults: users.count, startIndex: start_index, itemsPerPage: page.size, Resources: page.map { resource(it) } })
  end

  def show
    render_scim resource(User.find(request.path_parameters[:id]))
  end

  def create
    user = User.new
    save user, **user_attributes
    render_scim resource(user), status: :created, location: scim_user_url(user)
  end

  # Okta's Classic apps PUT the whole user. Its other apps PATCH only what changes.
  def update
    attributes = request.put? ? user_attributes : patched_attributes

    User.transaction do
      user = User.lock.find(request.path_parameters[:id])
      save user, **attributes
      render_scim resource(user)
    end
  end

  def method_not_allowed
    headers["Allow"] = request.path_parameters[:id] ? "GET, PUT, PATCH" : "GET, POST"
    render_error :method_not_allowed, "The methods here are #{headers["Allow"]}."
  end

  def not_found
    render_error :not_found, "No SCIM resource is at this path."
  end

  private
    # A blank SCIM_TOKEN turns SCIM off. Docker Compose passes a variable that is not set as an empty one.
    def authenticate
      token = ENV["SCIM_TOKEN"]
      return if token.present? && authenticate_with_http_token { |given| ActiveSupport::SecurityUtils.secure_compare(given, token) }

      headers["WWW-Authenticate"] = "Bearer"
      render_error :unauthorized, "The bearer token is missing or wrong."
    end

    # Brings the user to the state that the request asks for, so a retried request changes nothing.
    def save(user, email_address: user.email_address, active: user.deactivated_at.nil?)
      User.transaction do
        user.update!(email_address:)
        active ? user.reactivate : user.deactivate
      end
    end

    # Okta asks only whether a userName exists. User normalizes the email address, so the filter ignores case.
    def filter
      filter = request.query_parameters["filter"] or return {}
      email_address = filter.to_s[/\AuserName eq "([^"]*)"\z/i, 1] or raise Error.new(:bad_request, %(The only filter is userName eq "<email address>".), "invalidFilter")
      { email_address: }
    end

    def query_integer(name)
      Integer(request.query_parameters[name], 10, exception: false)
    end

    # POST and PUT send the whole user. A PUT without active keeps the user active or deactivated.
    def user_attributes
      attributes_in(body).tap do |attributes|
        raise Error.new(:bad_request, "userName is required.", "invalidValue") unless attributes.key?(:email_address)
      end
    end

    # Okta replaces values as {"op":"replace","value":{"active":false}}. Other clients name the attribute in a path.
    def patched_attributes
      operations = body["Operations"]
      raise Error.new(:bad_request, "Operations must be a list.", "invalidSyntax") unless operations.is_a?(Array)

      operations.reduce({}) do |attributes, operation|
        raise Error.new(:bad_request, "Each operation must be a replace.", "invalidSyntax") unless operation.is_a?(Hash) && operation["op"].to_s.casecmp?("replace")

        attributes.merge attributes_in(operation["path"] ? { operation["path"] => operation["value"] } : operation["value"])
      end
    end

    # postie keeps userName and active, and ignores other attributes, such as name and password. Names ignore case.
    def attributes_in(scim)
      raise Error.new(:bad_request, "Attributes must be an object.", "invalidSyntax") unless scim.is_a?(Hash)

      scim.each_with_object({}) do |(name, value), attributes|
        case name.downcase
        when "username"
          raise Error.new(:bad_request, "userName must be a string.", "invalidValue") unless value.is_a?(String)
          attributes[:email_address] = value
        when "active"
          raise Error.new(:bad_request, "active must be true or false.", "invalidValue") unless value.in?([ true, false ])
          attributes[:active] = value
        end
      end
    end

    def body
      raise Error.new(:unsupported_media_type, "Send JSON as application/scim+json or application/json.") unless request.content_mime_type&.symbol.in?(%i[ scim json ])

      request.request_parameters
    end

    def resource(user)
      {
        schemas: [ USER_SCHEMA ],
        id: user.id.to_s,
        userName: user.email_address,
        active: user.deactivated_at.nil?,
        emails: [ { value: user.email_address, primary: true, type: "work" } ],
        meta: { resourceType: "User", created: user.created_at, lastModified: user.updated_at, location: scim_user_url(user) }
      }
    end

    def render_scim(body, **options)
      render json: body, content_type: Mime[:scim], **options
    end

    def render_taken
      render_error :conflict, "Another user has this userName.", "uniqueness"
    end

    def render_error(status, detail, scim_type = nil)
      render_scim({ schemas: [ ERROR_SCHEMA ], scimType: scim_type, detail:, status: Rack::Utils.status_code(status).to_s }.compact, status:)
    end
end
