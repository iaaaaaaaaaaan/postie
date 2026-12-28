# What is in no project: who came to postie or went, and what became of its projects. While there is one project, also
# who was added to it or removed, so the owner reads all about people in one place.
class Owner::ChangesController < ApplicationController
  include OwnerOnly

  def index
    changes = changes_of_postie.includes(:subject).newest_first
    changes = changes.where(id: ...params[:before].to_s.to_i) if params[:before]

    @changes = changes.limit(Change::PAGE).to_a
    @older = changes.offset(Change::PAGE).exists?
  end

  private
    # Whoever comes to postie is also added to the project, and one line says it.
    def changes_of_postie
      of_people = Change.where(project: Project.only_one, subject_type: "User")
      twice = { action: "created", subject_type: "User", subject_id: of_people.select(:subject_id) }

      Change.where(project: nil).where.not(twice).or(of_people)
    end
end
