class ConnectionsController < ApplicationController
  include DeletionKnown

  before_action :set_connection, only: %i[ edit update destroy ]
  before_action :set_ends, except: %i[ index destroy ]

  def index
    @connections = Connection.eager_load(:source, :destination).order("sources.name", "destinations.name", :id)
    @deletions = Change.deletions_of(@connections)
    @backlogs = Connection::Backlog.all
  end

  def new
    source_id = params[:source_id] || Event.newest_first.pick(:source_id)
    @connection = Connection.new(source: @sources.find { it.id.to_s == source_id.to_s } || @sources.first, destination: @destinations.find { it.id.to_s == params[:destination_id] } || @destinations.first)

    flash.now[:alert] = going_words if going_words

    redirect_to edit_connection_path(made_here, event_id: params[:event_id]) if made_here
  end

  def create
    @connection = Connection.new(connection_params)

    if made = @connection.save_once
      redirect_to (first_run? ? root_path : connections_path), notice: "Created #{made.name}.", about: helpers.dom_id(made)
    else
      render :new, status: :unprocessable_content
    end
  end

  def edit
  end

  def update
    if @connection.update(connection_params)
      redirect_to (first_run? || repairing?(@connection) ? root_path : connections_path), status: :see_other, notice: "Updated #{@connection.name}.", about: helpers.dom_id(@connection, :change)
    else
      render :edit, status: :unprocessable_content
    end
  end

  def destroy
    deletion = @connection.delete_later
    redirect_to connections_path, status: :see_other, notice: "Deleting #{@connection.name}.", about: nil, undo: deletion.id
  end

  private
    # In one query, so that a connection whose source or destination is being deleted comes whole or not at all.
    def set_connection
      @connection = Connection.eager_load(:source, :destination).find(params[:id])
    end

    # Nothing new connects to what is about to go. A connection keeps the ends that it has.
    def set_ends
      @sources = Source.staying.or(Source.where(id: @connection&.source_id)).order(:name)
      @destinations = Destination.staying.or(Destination.where(id: @connection&.destination_id)).order(:name)
    end

    # The connection that was made on the page of this address, as the editor gives it both ends when a person creates one. After
    # Back or a reload, the form would show the first message again and make a second connection of it.
    def made_here
      return unless params[:source_id] && params[:destination_id]

      @made_here ||= Connection.staying.where(source_id: params[:source_id], destination_id: params[:destination_id]).order(:id).last
    end

    # The wire goes on with a first run once there is a connection.
    def first_run? = FirstRun.new.step.in?(%i[ event message ])

    # An old link can name an end that is about to go, and the form has the others only.
    def going_words
      @going_words ||= [ Source.find_by(id: params[:source_id]), Destination.find_by(id: params[:destination_id]) ].compact.select(&:going?).map(&:name).presence&.then do |names|
        "#{names.to_sentence} #{names.many? ? "are" : "is"} about to be deleted, so nothing new connects to #{names.many? ? "them" : "it"}."
      end
    end

    def connection_params
      params.expect(connection: [ :source_id, :destination_id, :transform, :bundle_over, :bundle_within ])
    end
end
