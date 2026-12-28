class Users::DeactivationsController < ApplicationController
  include OwnerOnly

  before_action :set_user

  rescue_from ActiveRecord::RecordInvalid do |invalid|
    redirect_to users_path, status: :see_other, alert: invalid.record.errors.full_messages.to_sentence
  end

  def create
    @user.deactivate
    redirect_to users_path, notice: "Deactivated #{@user.name}."
  end

  def destroy
    @user.reactivate
    redirect_to users_path, status: :see_other, notice: "Reactivated #{@user.name}."
  end

  private
    def set_user
      @user = Current.project.users.find(params[:user_id])
    end
end
