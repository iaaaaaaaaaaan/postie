class DestinationsController < ApplicationController
  include DeletionKnown

  before_action :set_destination, only: %i[ edit update destroy ]

  def index
    @destinations = Destination.by_name
    @deletions = Change.deletions_of(@destinations)
  end

  def new
    @destination = kind.new(name: (kind.title if Destination.none?))
    # Also for the frame, whose page has another URL. Turbo learns that URL only from a page with the same head.
    render layout: "application"
  end

  def create
    @destination = kind.new(destination_params(kind))

    if made = @destination.save_once
      redirect_to after_create(made), notice: "Created #{made.name}.", about: helpers.dom_id(made)
    else
      render :new, status: :unprocessable_content
    end
  end

  def edit
  end

  def update
    if @destination.update(destination_params(@destination.class))
      redirect_to (FirstRun.new.stuck? || repairing?(@destination) ? root_path : destinations_path), status: :see_other, notice: "Updated #{@destination.name}.", about: helpers.dom_id(@destination, :change)
    else
      render :edit, status: :unprocessable_content
    end
  end

  def destroy
    deletion = @destination.delete_later
    redirect_to destinations_path, status: :see_other, notice: "Deleting #{@destination.name}.", about: nil, undo: deletion.id
  end

  private
    def set_destination
      @destination = Destination.working.find(params[:id])
    end

    # A signed destination shows its secret first. While nothing is connected, the way goes on to what is still missing.
    def after_create(destination)
      if destination.signed? then edit_destination_path(destination)
      elsif FirstRun.new.step.in?(%i[ source event ]) then root_path
      elsif Source.staying.exists? && Connection.staying.none? then new_connection_path(destination_id: destination)
      else destinations_path
      end
    end

    def kind
      params[:kind] ? Destination.find_kind(params[:kind]) : Destination.kinds.first
    end

    def destination_params(kind)
      params.expect(destination: [ :name, *kind.fields.map(&:name) ])
    end
end
