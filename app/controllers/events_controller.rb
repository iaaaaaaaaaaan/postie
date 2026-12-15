class EventsController < ApplicationController
  PER_PAGE = 50

  def index
    @sources = Source.order(:name)
    @source = Source.find(params.expect(:source_id)) if params[:source_id].present?

    events = @source ? @source.events : Event.all
    @total = events.count
    @last_page = @total.ceildiv(PER_PAGE).clamp(1..)
    @page = params[:page].to_s.to_i.clamp(1, @last_page)
    @events = events.previews.newest_first.limit(PER_PAGE).offset(PER_PAGE * (@page - 1))
  end

  def show
    @event = Event.find(params[:id])
    @deliveries = @event.deliveries.includes(:attempts, connection: :destination).order(:id)
  end
end
