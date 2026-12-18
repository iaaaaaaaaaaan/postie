class Connections::PausesController < ApplicationController
  before_action :set_connection

  def create
    @connection.pause
    redirect_back_or_to connections_path, status: :see_other, notice: "Paused #{@connection.name}. postie still takes every event, and holds its deliveries until you resume."
  end

  def destroy
    held = @connection.deliveries.pending.count
    @connection.resume
    redirect_back_or_to connections_path, status: :see_other, notice: "Resumed #{@connection.name}.#{" #{helpers.pluralize(held, "held delivery")} #{held == 1 ? "goes" : "go"} out now, oldest first." if held.positive?}"
  end

  private
    def set_connection
      @connection = Connection.find(params[:connection_id])
    end
end
