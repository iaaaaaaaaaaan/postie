class Sources::EventsController < ApplicationController
  def index
    source = Source.find(params[:source_id])
    count = source.newest_events.count
    events = source.recent_events

    render json: { **ways_in(source), events: events.map(&:envelope), left_out: count - events.size }
  end

  private
    def ways_in(source)
      { kind: source.kind, hook_url: (hook_url(source.token) unless source.watch || source.mail?), mail_address: (source.mail_address if source.mail?) }
    end
end
