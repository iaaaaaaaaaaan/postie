class Users::AdminsController < ApplicationController
  include AdminOnly

  before_action -> { @membership = membership_of(params[:user_id]) }

  def create
    @membership.update!(admin: true)
    redirect_to users_path, notice: "#{@membership.user.name} is an admin now."
  end

  def destroy
    if @membership.update(admin: false)
      redirect_to users_path, status: :see_other, notice: "#{@membership.user.name} is no longer an admin."
    else
      redirect_to users_path, status: :see_other, alert: @membership.errors.full_messages.to_sentence
    end
  end
end
