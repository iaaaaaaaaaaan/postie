class ConnectionsController < ApplicationController
  before_action :set_connection, only: %i[ edit update destroy ]
  before_action :set_ends, except: %i[ index destroy ]

  def index
    @connections = Connection.taking_events.eager_load(:source, :destination, :subscription).order("sources.name", "destinations.name", :id)
    @held = Delivery.pending.group(:connection_id).count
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
    agent = @connection.destination if @connection.subscription
    @connection.destroy!
    redirect_to agent ? edit_destination_path(agent) : connections_path, status: :see_other, notice: "Deleted #{@connection.name}."
  end

  private
    def set_connection
      @connection = Connection.find(params[:id])
    end

    # What an AI agent asked for goes from that source to that agent, and nowhere else.
    def set_ends
      if @connection&.subscription
        @sources, @destinations = [ @connection.source ], [ @connection.destination ]
      else
        @sources = Source.order(:name)
        @destinations = Destination.where.not(type: Destination.kinds.select(&:subscribes?).map(&:name)).order(:name)
      end
    end

    def connection_params
      params.expect(connection: [ :source_id, :destination_id, :transform, :bundle_over, :bundle_within ])
    end
end
