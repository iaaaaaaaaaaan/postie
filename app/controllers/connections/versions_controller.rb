# One version, for the editor of its connection.
class Connections::VersionsController < ApplicationController
  def show
    version = Connection::Version.find_by!(params.permit(:connection_id, :id))

    render json: version.slice(:kind, :transform)
  end
end
