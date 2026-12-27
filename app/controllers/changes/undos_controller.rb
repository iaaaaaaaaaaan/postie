class Changes::UndosController < ApplicationController
  def create
    change = Change.find(params[:change_id])

    if refusal = Change::Undo.new(change, by: Current.user).run
      redirect_back_or_to changes_path, status: :see_other, alert: refusal
    elsif change.deleted? && !change.subject.staying?
      redirect_back_or_to changes_path, status: :see_other, flash: { info: still_deleted(change) }
    else
      redirect_back_or_to changes_path, status: :see_other, notice: undone(change), about: helpers.dom_id(change)
    end
  end

  private
    # A connection goes with either end.
    def still_deleted(change)
      "Its source or its destination is deleted too. Undo that as well to keep #{change.subject_name}."
    end

    def undone(change)
      change.deleted? ? "#{change.subject_name} stays, and lost nothing." : "Undid “#{change.done} by #{change.actor_name}” on #{change.subject_name}."
    end
end
