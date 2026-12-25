class ChangesController < ApplicationController
  def index
    @at = params[:at].to_s[/\A[a-z]+(:\d+)?\z/]
    @by = params[:by].to_s.delete("\0").presence
    @authors = Change.authors

    changes = Change.includes(:subject, :undoes, :undone_by).newest_first
    changes = changes.at(@at) if @at
    changes = changes.by(@by) if @by
    changes = changes.where(id: ...params[:before].to_s.to_i) if params[:before]

    @changes = changes.limit(Change::PAGE).to_a
    @older = changes.offset(Change::PAGE).exists?
    @names = Change::Names.new(@changes)
    load_parts
  end

  private
    # Whether an undo is possible depends on the whole setup of a thing, and some of that is in other tables.
    def load_parts
      { Source => :watch, User => :handles }.each do |model, part|
        ActiveRecord::Associations::Preloader.new(records: @changes.filter_map(&:subject).grep(model).uniq, associations: part).call
      end
    end
end
