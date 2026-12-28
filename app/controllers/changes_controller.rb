class ChangesController < ApplicationController
  def index
    @at = params[:at].to_s[/\A[a-z]+(:\d+)?\z/]
    @by = params[:by].to_s.delete("\0").presence

    changes = Current.project.changes_to_show.includes(subject: %i[ source destination ]).newest_first
    changes = changes.at(@at) if @at
    changes = changes.where(actor_name: @by) if @by
    changes = changes.where(id: ...params[:before].to_s.to_i) if params[:before]

    @changes = changes.limit(Change::PAGE).to_a
    @older = changes.offset(Change::PAGE).exists?
  end
end
