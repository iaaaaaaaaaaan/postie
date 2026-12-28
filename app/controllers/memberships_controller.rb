# The owner can join any project, so that one that nobody is left in gets users again. Its log says that they did.
class MembershipsController < ApplicationController
  include OwnerOnly

  def create
    project = Project.find(params.expect(:project_id))
    Current.user.memberships.find_or_create_by!(project:)

    redirect_to projects_path, status: :see_other,
      notice: "You are in #{project.name} now.", about: helpers.dom_class(Project)
  end

  def destroy
    membership = Current.user.memberships.find(params[:id])

    if membership.destroy
      redirect_to projects_path, status: :see_other,
        notice: "You left #{membership.project.name}.", about: helpers.dom_class(Project)
    else
      redirect_to projects_path, status: :see_other, alert: membership.errors.full_messages.to_sentence
    end
  end
end
