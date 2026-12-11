class Users::DeactivationsController < ApplicationController
  before_action :set_user

  def create
    if @user == Current.user
      redirect_to users_path, alert: "You cannot deactivate yourself."
    else
      @user.deactivate
      redirect_to users_path, notice: "Deactivated #{@user.email_address}."
    end
  end

  def destroy
    @user.reactivate
    redirect_to users_path, status: :see_other, notice: "Reactivated #{@user.email_address}."
  end

  private
    def set_user
      @user = User.find(params[:user_id])
    end
end
