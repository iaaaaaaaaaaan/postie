class Sources::EventsController < ApplicationController
  def index
    source = Source.find(params[:source_id])

    render json: { hook_url: hook_url(source.token), events: source.recent_events.map(&:envelope) }
  end
end
