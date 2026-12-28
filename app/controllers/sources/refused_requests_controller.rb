class Sources::RefusedRequestsController < ApplicationController
  before_action -> { @source = Current.project.sources.staying.find(params[:source_id]) }

  def index
    @refused_requests = @source.refused_requests.without_bodies.newest_first
  end

  def show
    @refused_request = @source.refused_requests.with_start_of_body.find(params[:id])
  end
end
