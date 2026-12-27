class ChangesController < ApplicationController
  def index
    @at = params[:at].to_s[/\A[a-z]+(:\d+)?\z/]
    @by = params[:by].to_s.delete("\0").presence
    @authors = Change.authors

    changes = Change.includes(:undoes, :undone_by, :subject).newest_first
    changes = changes.at(@at) if @at
    changes = changes.by(@by) if @by
    changes = changes.where(id: ...params[:before].to_s.to_i) if params[:before]

    @changes = changes.limit(Change::PAGE).to_a
    @older = changes.offset(Change::PAGE).exists?
    @names = Change::Names.new(@changes)

    connections = @changes.map(&:subject).grep(Connection)
    ActiveRecord::Associations::Preloader.new(records: connections, associations: %i[ source destination ]).call
  end
end
