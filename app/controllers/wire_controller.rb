class WireController < ApplicationController
  def show
    project = Current.project
    source = project.sources.staying.find(params.expect(:source_id)) if params[:source_id].present?
    cause = project.causes.find_by(id: params[:cause_id]) if params[:cause_id].present?
    filters = params.permit(:find, :range, :attention, :choose, :before, :limit).to_h.symbolize_keys

    @wire = Wire.new(project, source:, cause:, **filters)
    @first_run = FirstRun.new(project) # read before the sources, which then show what was deleted since
    @sources = Wire.sources(project).to_a
  end
end
