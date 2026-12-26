class ChangesController < ApplicationController
  def index
    @at = params[:at].to_s[/\A[a-z]+(:\d+)?\z/]
    @by = params[:by].to_s.delete("\0").presence
    @authors = Change.authors

    # Whether an undo is possible depends on the whole setup of a thing, and a user has handles.
    changes = Change.includes(:undoes, :undone_by, subject: :handles).newest_first
    changes = changes.at(@at) if @at
    changes = changes.by(@by) if @by
    changes = changes.where(id: ...params[:before].to_s.to_i) if params[:before]

    @changes = changes.limit(Change::PAGE).to_a
    @older = changes.offset(Change::PAGE).exists?
    @names = Change::Names.new(@changes)
  end
end
