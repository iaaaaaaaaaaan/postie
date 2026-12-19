# One version, for the editor of its connection. It can have a credential in its code, so no cache keeps it.
class Connections::VersionsController < ApplicationController
  def show
    version = Connection::Version.find_by!(params.permit(:connection_id, :id))
    no_store

    render json: version.slice(:kind, :transform)
  end
end
