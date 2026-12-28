# Only an admin of a project changes who is in it, and who its admins are.
module AdminOnly
  extend ActiveSupport::Concern

  included do
    before_action :require_admin
  end

  private
    def require_admin
      redirect_to users_path, status: :see_other, alert: helpers.who_changes_users unless helpers.admin?
    end

    # Nobody changes their own place in a project, or that of the owner.
    def membership_of(id)
      Current.project.memberships.find_by!(user: User.people.where(id:).excluding(Current.user))
    end
end
