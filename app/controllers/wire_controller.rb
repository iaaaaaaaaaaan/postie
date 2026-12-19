class WireController < ApplicationController
  def show
    source = Source.find(params.expect(:source_id)) if params[:source_id].present?

    @wire = Wire.new(source:, **params.permit(:find, :range, :attention, :before, :limit).to_h.symbolize_keys)
    @wire = @wire.down_to(request.headers["X-Wire-Last"].to_i) if request.headers["X-Wire-Last"]
    @sources = Wire.sources.to_a
  end
end
