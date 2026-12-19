class Users::HandlesController < ApplicationController
  before_action :set_user

  def edit
  end

  def update
    if @user.update_handles(params.expect(user: { handles_attributes: [ %i[ kind name ] ] })[:handles_attributes])
      redirect_to users_path, status: :see_other, notice: "Saved the handles of #{@user.email_address}."
    else
      render :edit, status: :unprocessable_content
    end
  end

  private
    def set_user
      @user = User.find(params[:user_id])
    end
end
