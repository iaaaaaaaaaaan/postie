class Owner::Users::DeactivationsController < ApplicationController
  include OwnerOnly

  before_action -> { @user = User.find(params[:user_id]) }

  # The button is on two pages.
  rescue_from ActiveRecord::RecordInvalid do |invalid|
    redirect_back_or_to owner_users_path, status: :see_other, alert: invalid.record.errors.full_messages.to_sentence
  end

  def create
    @user.deactivate
    redirect_back_or_to owner_users_path, notice: "Deactivated #{@user.name}."
  end

  def destroy
    @user.reactivate
    redirect_back_or_to owner_users_path, status: :see_other, notice: "Reactivated #{@user.name}."
  end
end
