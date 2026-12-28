class Owner::Users::MembershipsController < ApplicationController
  include OwnerOnly

  def create
    user = User.find(params[:user_id])
    project = Project.find(params.expect(:project_id))
    user.memberships.find_or_create_by!(project:)

    redirect_to owner_users_path, notice: "Added #{user.name} to #{project.name}."
  end
end
