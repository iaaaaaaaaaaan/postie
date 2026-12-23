class Users::DeactivationsController < ApplicationController
  before_action :set_user

  def create
    if refusal = @user.refusal_for(Current.user, "deactivated_at" => true)
      redirect_to users_path, alert: refusal
    else
      @user.deactivate
      redirect_to users_path, notice: "Deactivated #{@user.name}.", about: helpers.dom_id(@user, :change)
    end
  end

  def destroy
    if refusal = @user.refusal_for(Current.user, "deactivated_at" => nil)
      redirect_to users_path, status: :see_other, alert: refusal
    else
      @user.reactivate
      redirect_to users_path, status: :see_other, notice: "Reactivated #{@user.name}.", about: helpers.dom_id(@user, :change)
    end
  end

  private
    def set_user
      @user = User.find(params[:user_id])
    end
end
