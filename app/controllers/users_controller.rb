class UsersController < ApplicationController
  def index
    @users = User.includes(:handles).order(:email_address)
    @changes = Change.newest_of(@users)
  end

  def new
    @user = User.new
  end

  def create
    @user = User.new(params.expect(user: [ :email_address ]))

    if @user.save
      PasswordsMailer.reset(@user).deliver_later
      redirect_to users_path, notice: "Added #{@user.email_address}."
    else
      render :new, status: :unprocessable_content
    end
  end
end
