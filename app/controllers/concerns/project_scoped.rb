# The address of a page says which project it is of. Somebody who is not in that project gets the answer of an address
# that does not exist.
module ProjectScoped
  extend ActiveSupport::Concern

  included do
    before_action :set_project, if: -> { Current.user }
  end

  # Rails puts it into each address that has a project.
  def default_url_options
    { path_params: { project_id: Current.project&.id } }
  end

  private
    def set_project
      if request.path_parameters.key?(:project_id)
        Current.project = project_in_address
      else
        Current.project = Current.user.projects.first
      end
    end

    def project_in_address
      project = Current.user.projects.find_by(id: request.path_parameters[:project_id])
      project || raise(ActionController::RoutingError, "No project has this address.")
    end
end
