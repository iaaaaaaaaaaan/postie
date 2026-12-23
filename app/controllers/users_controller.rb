class UsersController < ApplicationController
  before_action -> { redirect_to users_path, alert: "Only the owner adds users while SSO is on." if Current.user.under_sso? }, only: %i[ new create ]

  def index
    @users = User.includes(:handles).order(:full_name, :email_address)
    @changes = Change.newest_of(@users)
  end

  def new
    @user = User.new
  end

  def create
    @user = User.new(params.expect(user: [ :email_address ]))

    if @user.save
      PasswordsMailer.reset(@user).deliver_later
      redirect_to users_path, notice: "Added #{@user.email_address}.", about: helpers.dom_id(@user)
    else
      render :new, status: :unprocessable_content
    end
  end
end
