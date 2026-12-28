class Membership < ApplicationRecord
  belongs_to :project
  belongs_to :user

  after_create -> { log nil, project_id }
  after_destroy -> { log project_id, nil }

  # The open pages of somebody who left look again, and find nothing.
  after_destroy_commit -> { OpenPages.refresh { project } }

  private
    # In the log of the project, which everybody in it reads.
    def log(was, is)
      Change.record(user, "updated", { "project_id" => [ was, is ] }, project_id)
    end
end
