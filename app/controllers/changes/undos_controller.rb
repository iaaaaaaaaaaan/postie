class Changes::UndosController < ApplicationController
  def create
    change = Current.project.changes_to_show.find(params[:change_id])

    if !change.undo
      redirect_back_or_to changes_path, status: :see_other, alert: change.errors.full_messages.to_sentence
    elsif change.subject.staying?
      redirect_back_or_to changes_path, status: :see_other, notice: undone(change)
    else
      redirect_back_or_to changes_path, status: :see_other, flash: { info: still_deleted(change) }
    end
  end

  private
    def undone(change)
      if change.deletion?
        "#{change.subject_name} stays, and lost nothing."
      else
        "Undid “#{change.sentence}”."
      end
    end

    # A connection goes with either end.
    def still_deleted(change)
      "Its source or its destination is deleted too. Undo that as well to keep #{change.subject_name}."
    end
end
