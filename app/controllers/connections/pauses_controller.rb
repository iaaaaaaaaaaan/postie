class Connections::PausesController < ApplicationController
  before_action :set_connection

  # The list and the page of the connection say what happens now, so neither needs a notice.
  def create
    @connection.pause
    redirect_back_or_to connections_path, status: :see_other
  end

  def destroy
    @connection.resume
    redirect_back_or_to connections_path, status: :see_other
  end

  private
    def set_connection
      @connection = Current.project.connections.staying.find(params[:connection_id])
    end
end
