class Users::HandlesController < ApplicationController
  before_action :set_user

  def edit
  end

  def update
    if @user.update(params.expect(user: { handles_attributes: [ %i[ id kind name ] ] }))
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
