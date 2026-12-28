class Sources::RefusedRequests::BodiesController < ApplicationController
  def show
    source = Current.project.sources.staying.find(params[:source_id])
    refused_requests = source.refused_requests.where.not(body: nil)
    refused_request = refused_requests.without_bodies.find(params[:refused_request_id])

    send_in_pieces refused_request, :body, filename: "refused-request-#{refused_request.id}.txt", type: "text/plain"
  end
end
