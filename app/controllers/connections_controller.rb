class ConnectionsController < ApplicationController
  include DeletionKnown

  before_action :set_connection, only: %i[ edit update destroy ]
  before_action :set_ends, except: %i[ index destroy ]

  def index
    @connections = Connection.eager_load(:source, :destination).order("sources.name", "destinations.name", :id)
    @changes = Change.newest_of(@connections)
  end

  def new
    @connection = Connection.new(destination: @destinations.first)
    @connection.transform = @connection.starter if @connection.destination
  end

  def create
    @connection = Connection.new(connection_params)

    if @connection.save
      redirect_to connections_path, notice: "Created #{@connection.name}."
    else
      render :new, status: :unprocessable_content
    end
  end

  def edit
  end

  def update
    if @connection.update(connection_params)
      redirect_to connections_path, status: :see_other, notice: "Updated #{@connection.name}."
    else
      render :edit, status: :unprocessable_content
    end
  end

  def destroy
    @connection.delete_later
    redirect_to connections_path, status: :see_other, notice: "Deleting #{@connection.name}. Undo takes that back."
  end

  private
    def set_connection
      @connection = Connection.find(params[:id])
    end

    def set_ends
      @sources = Source.order(:name)
      @destinations = Destination.order(:name)
    end

    def connection_params
      params.expect(connection: [ :source_id, :destination_id, :transform ])
    end
end
