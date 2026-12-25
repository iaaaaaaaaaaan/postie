class WireController < ApplicationController
  def show
    source = Source.find(params.expect(:source_id)) if params[:source_id].present?

    cause = Cause.find_by(id: params[:cause_id]) if params[:cause_id].present?

    @wire = Wire.new(source:, cause:, **params.permit(:find, :range, :attention, :choose, :before, :limit).to_h.symbolize_keys)
    @wire = @wire.down_to(request.headers["X-Wire-Last"].to_i) if request.headers["X-Wire-Last"]
    @first_run = FirstRun.new # read before the sources, which then show what was deleted since
    @sources = Wire.sources.to_a
  end
end
