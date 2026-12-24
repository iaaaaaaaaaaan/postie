class Sources::EventsController < ApplicationController
  OLDER = 10 # at most, at once

  # What the editor of a connection starts with, or the events of one group before another event.
  def index
    source = Source.find(params[:source_id])

    if params[:before]
      render json: group_json(source.examples_before(source.events.find(params[:before]), params[:count].to_i.clamp(1, OLDER)))
    else
      render json: {
        hook_url: (hook_url(source.token) unless source.watch), none: "No events #{helpers.so_far source}",
        groups: source.examples(also: params[:event_id]).map { group_json(it) }
      }
    end
  end

  private
    def group_json(group)
      { **group.to_h, events: group.events.map(&:envelope) }
    end
end
