class Scim::UsersController < Scim::BaseController
  USER_SCHEMA = "urn:ietf:params:scim:schemas:core:2.0:User"
  # A PATCH path as RFC 7644 Figure 7 defines it, such as active, name.givenName, or emails[type eq "work"].value, with an optional schema URI
  # in front. postie checks no filter in brackets, because it reads no path that has one.
  ATTRIBUTE_NAME = /[a-z$][\w$-]*/i
  PATH = /\A([a-z][a-z\d+.-]*:\S+:)?#{ATTRIBUTE_NAME}(\.#{ATTRIBUTE_NAME})?(\[.+\](\.#{ATTRIBUTE_NAME})?)?\z/i

  rescue_from(ActiveRecord::RecordNotFound) { render_error :not_found, "No user has this id." }
  rescue_from(ActiveRecord::RecordNotUnique) { render_taken }
  rescue_from ActiveRecord::RecordInvalid do |invalid|
    if invalid.record.errors.of_kind?(:email_address, :taken)
      render_taken
    else
      render_error :bad_request, "userName must be an email address.", "invalidValue"
    end
  end

  def index
    users = User.people.where(filter).order(:id)
    page = users.offset(start_index - 1).limit(count).to_a

    render_scim({ schemas: [ LIST_SCHEMA ], totalResults: users.count, startIndex: start_index, itemsPerPage: page.size, Resources: page.map { resource(it) } })
  end

  def show
    render_scim resource(User.people.find(request.path_parameters[:id]))
  end

  # For an account of before, the answer has to be a conflict, and the provider looks for the account then. What it said of
  # the person counts all the same. It would say it again with its next sync only, which can be hours away.
  def create
    attributes = user_attributes
    user = User.people.find_or_initialize_by(attributes.slice(:email_address))
    is_new = user.new_record?
    user.provision(active: true, **attributes)

    if is_new
      render_scim resource(user), status: :created, location: scim_user_url(user)
    else
      render_taken
    end
  end

  def update
    attributes = request.put? ? user_attributes : patched_attributes

    User.transaction do
      user = User.people.lock.find(request.path_parameters[:id])
      user.provision(**attributes)
      render_scim resource(user)
    end
  end

  def destroy
    User.transaction { User.people.lock.find(request.path_parameters[:id]).provision(active: false) }
    head :no_content
  end

  def method_not_allowed
    headers["Allow"] = request.path_parameters[:id] ? "GET, PUT, PATCH, DELETE" : "GET, POST"
    render_error :method_not_allowed, "The methods here are #{headers["Allow"]}."
  end

  private
    def filter
      filter = request.query_parameters["filter"] or return {}
      email_address = filter.to_s[/\AuserName eq "([^"\0]*)"\z/i, 1] or raise Error.new(:bad_request, %(The only filter is userName eq "<email address>".), "invalidFilter")
      { email_address: }
    end

    def user_attributes
      attributes_in(body).tap do |attributes|
        raise Error.new(:bad_request, "userName is required.", "invalidValue") unless attributes.key?(:email_address)
      end
    end

    def patched_attributes
      operations = body["Operations"]
      raise Error.new(:bad_request, "Operations must be a list.", "invalidSyntax") unless operations.is_a?(Array)

      operations.reduce({}) do |attributes, operation|
        raise Error.new(:bad_request, "Each operation must be a replace.", "invalidSyntax") unless operation.is_a?(Hash) && operation["op"].to_s.casecmp?("replace")
        path = operation["path"]
        raise Error.new(:bad_request, %(path must name an attribute, such as "active".), "invalidPath") unless path.nil? || (path.is_a?(String) && path.match?(PATH))

        attributes.merge attributes_in(path ? { path => operation["value"] } : operation["value"])
      end
    end

    def attributes_in(scim)
      raise Error.new(:bad_request, "Attributes must be an object.", "invalidSyntax") unless scim.is_a?(Hash)

      scim.each_with_object({}) do |(name, value), attributes|
        case name.downcase.delete_prefix("#{USER_SCHEMA.downcase}:")
        when "username"
          raise Error.new(:bad_request, "userName must be a string without a NUL character.", "invalidValue") unless value.is_a?(String) && value.exclude?("\0")
          attributes[:email_address] = value
        when "active"
          raise Error.new(:bad_request, "active must be true or false.", "invalidValue") unless value.in?([ true, false ])
          attributes[:active] = value
        end
      end
    end

    def body
      raise Error.new(:unsupported_media_type, "Send JSON as application/scim+json or application/json.") unless request.content_mime_type&.symbol.in?(%i[ scim json ])

      json = request.raw_post.dup.force_encoding(Encoding::UTF_8)
      raise ActionController::BadRequest unless json.valid_encoding?

      JSON.parse(json).tap do |body|
        raise Error.new(:bad_request, "The body must be an object.", "invalidSyntax") unless body.is_a?(Hash)
      end
    end

    def resource(user)
      {
        schemas: [ USER_SCHEMA ],
        id: user.id.to_s,
        userName: user.email_address,
        active: user.active_at_provider?,
        emails: [ { value: user.email_address, primary: true, type: "work" } ],
        meta: { resourceType: "User", created: user.created_at, lastModified: user.updated_at, location: scim_user_url(user) }
      }
    end

    def render_taken
      render_error :conflict, "Another user has this userName.", "uniqueness"
    end
end
