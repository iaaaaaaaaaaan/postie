class Membership < ApplicationRecord
  belongs_to :project
  belongs_to :user
  has_many :alerts

  scope :admins, -> { where(admin: true, user: User.active) }

  # The owner is an admin wherever they are.
  before_create -> { self.admin ||= user.owner? }

  # In the transaction of the change, so one stays when two admins remove each other at the same moment.
  before_update :keep_an_admin, if: :admin_changed?
  before_destroy :keep_an_admin

  after_create -> { log "project_id", [ nil, project_id ] }
  after_update -> { log "admin", saved_change_to_admin }, if: :saved_change_to_admin?
  after_destroy -> { log "project_id", [ project_id, nil ] }

  # The open pages of somebody who left look again, and find nothing.
  after_destroy_commit -> { OpenPages.refresh { project } }

  private
    def keep_an_admin
      if project.admins.reload == [ user ]
        errors.add :base, "#{project.name} needs an admin. Make somebody else an admin first."
        throw :abort
      end
    end

    # In the log of the project, which everybody in it reads.
    def log(column, values)
      Change.record(user, "updated", { column => values }, project_id)
    end
end
