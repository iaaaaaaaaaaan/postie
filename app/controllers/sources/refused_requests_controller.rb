class Sources::RefusedRequestsController < ApplicationController
  before_action -> { @source = Source.staying.find(params[:source_id]) }

  def index
    @refused_requests = @source.refused_requests.kept.without_bodies.newest_first
  end

  def show
    @refused_request = @source.refused_requests.kept.with_start_of_body.find(params[:id])
  end
end
