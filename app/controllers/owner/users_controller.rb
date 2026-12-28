class Owner::UsersController < ApplicationController
  include OwnerOnly

  def index
    @waiting = User.waiting.by_name.includes(:sessions)
    others = User.excluding(@waiting).by_name.includes(memberships: :project)
    @users = others.partition { |user| !user.deactivated? }.flatten
    @projects = Project.by_name
  end
end
