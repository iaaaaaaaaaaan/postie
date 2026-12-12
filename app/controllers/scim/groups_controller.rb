class Scim::GroupsController < Scim::BaseController
  def index
    render_scim({ schemas: [ LIST_SCHEMA ], totalResults: 0, startIndex: start_index, itemsPerPage: 0, Resources: [] })
  end
end
