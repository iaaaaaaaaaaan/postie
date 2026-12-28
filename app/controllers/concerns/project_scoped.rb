# The address of a page says which project it is of. Any other page is around the project that a person looked at last.
module ProjectScoped
  extend ActiveSupport::Concern

  included do
    before_action :enter_project, if: -> { Current.user }
  end

  # Rails puts it into each address that has a project.
  def default_url_options
    { path_params: { project_id: Current.project&.id } }
  end

  private
    def enter_project
      Current.project = project_in_cookie || Current.user.projects.by_name.first

      if Current.project.nil? && !Current.user.owner?
        render "projects/none", layout: "signed_out", formats: :html, status: request.get? ? :ok : :forbidden
      elsif request.path_parameters.key?(:project_id)
        Current.project = project_in_address
      end
    end

    # Only the browser knows what a person looks at, so project.js says it.
    def project_in_cookie
      Current.user.projects.find_by(id: cookies[:project_id])
    end

    # Somebody who is not in that project gets the answer of an address that does not exist.
    def project_in_address
      project = Current.user.projects.find_by(id: request.path_parameters[:project_id])
      project || raise(ActionController::RoutingError, "No project has this address.")
    end
end
