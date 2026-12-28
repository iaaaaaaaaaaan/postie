class ProjectsController < ApplicationController
  include OwnerOnly

  skip_before_action :require_owner, only: %i[ edit update destroy ]
  before_action :set_project, only: %i[ edit update destroy ]

  def index
    @projects = Project.by_name.includes(:memberships, :users)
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
      redirect_to after_deletion_path, status: :see_other,
        notice: "Deleted #{@project.name}.", about: helpers.dom_class(Project)
    else
      redirect_to edit_project_path(@project), status: :see_other, alert: "#{@project.name} was not deleted."
    end
  end

  private
    def set_project
      @project = Current.user.projects_to_run.find(params[:id])
    end

    def after_deletion_path
      if !Current.user.owner?
        root_path
      elsif Project.many?
        projects_path
      else
        account_path
      end
    end

    def project_params
      params.expect(project: [ :name ])
    end
end
