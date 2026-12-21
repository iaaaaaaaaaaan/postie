class Sources::EventsController < ApplicationController
  def index
    source = Source.find(params[:source_id])
    count = source.newest_events.count
    events = source.recent_events

    render json: { hook_url: (hook_url(source.token) unless source.watch), events: events.map(&:envelope), left_out: count - events.size }
  end
end
