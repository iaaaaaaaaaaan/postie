class ConnectionsController < ApplicationController
  before_action :set_connection, only: %i[ edit update destroy ]
  before_action :set_ends, except: %i[ index destroy ]

  def index
    @connections = Connection.eager_load(:source, :destination).order("sources.name", "destinations.name", :id)
    @backlogs = Connection::Backlog.all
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
      redirect_to after_repair(@connection) || connections_path, status: :see_other, notice: "Updated #{@connection.name}."
    else
      render :edit, status: :unprocessable_content
    end
  end

  def destroy
    @connection.destroy!
    redirect_to connections_path, status: :see_other, notice: "Deleted #{@connection.name}."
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
      params.expect(connection: [ :source_id, :destination_id, :transform, :bundle_over, :bundle_within ])
    end
end
