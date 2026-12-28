class ProjectsController < ApplicationController
  include OwnerOnly

  before_action :set_project, only: %i[ edit update destroy ]

  def index
    @projects = Project.by_name.includes(:memberships)
  end

  def new
    @project = Project.new
  end

  def create
    @project = Project.new(project_params)
    @project.memberships.new(user: Current.user, admin: true)

    if @project.save
      redirect_to wire_path(@project)
    else
      render :new, status: :unprocessable_content
    end
  end

  def edit
  end

  def update
    if @project.update(project_params)
      redirect_to edit_project_path(@project), status: :see_other,
        notice: "Saved #{@project.name}.", about: helpers.dom_id(@project)
    else
      render :edit, status: :unprocessable_content
    end
  end

  def destroy
    if @project.destroy
      redirect_to Project.many? ? projects_path : account_path, status: :see_other,
        notice: "Deleted #{@project.name}.", about: helpers.dom_class(Project)
    else
      redirect_to edit_project_path(@project), status: :see_other, alert: "#{@project.name} was not deleted."
    end
  end

  private
    def set_project
      @project = Project.find(params[:id])
    end

    def project_params
      params.expect(project: [ :name ])
    end
end
