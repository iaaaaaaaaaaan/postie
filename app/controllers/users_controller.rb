class UsersController < ApplicationController
  before_action -> { redirect_to users_path, alert: "Only the owner adds users while SSO is on." if Current.user.under_sso? }, only: %i[ new create ]

  def index
    @users = Current.project.users.by_name
  end

  def new
    @user = User.new
  end

  def create
    email_address = params.expect(user: [ :email_address ])[:email_address]
    @user = User.find_or_initialize_by(email_address:)
    new_to_postie = @user.new_record?

    if add_to_project
      PasswordsMailer.reset(@user).deliver_later if new_to_postie
      redirect_to users_path, notice: "Added #{@user.email_address}."
    else
      render :new, status: :unprocessable_content
    end
  end

  private
    # In one transaction, so that two presses at once do not both add somebody.
    def add_to_project
      Membership.transaction do
        if Current.project.users.include?(@user)
          @user.errors.add(:email_address, :taken)
          false
        else
          @user.memberships.new(project: Current.project)
          @user.save
        end
      end
    end
end
