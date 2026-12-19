class DestinationsController < ApplicationController
  include DeletionKnown

  before_action :set_destination, only: %i[ edit update destroy ]

  def index
    @destinations = Destination.order(:name)
    @changes = Change.newest_of(@destinations)
  end

  def new
    @destination = kind.new
  end

  def create
    @destination = kind.new(destination_params(kind))

    if @destination.save
      redirect_to @destination.signed? ? edit_destination_path(@destination) : destinations_path, notice: "Created #{@destination.name}."
    else
      render :new, status: :unprocessable_content
    end
  end

  def edit
  end

  def update
    if @destination.update(destination_params(@destination.class))
      redirect_to destinations_path, status: :see_other, notice: "Updated #{@destination.name}."
    else
      render :edit, status: :unprocessable_content
    end
  end

  def destroy
    @destination.delete_later
    redirect_to destinations_path, status: :see_other, notice: "Deleting #{@destination.name}. Undo takes that back."
  end

  private
    def set_destination
      @destination = Destination.find(params[:id])
    end

    def kind
      params[:kind] ? Destination.find_kind(params[:kind]) : Destination.kinds.first
    end

    def destination_params(kind)
      params.expect(destination: [ :name, *kind.fields.map(&:name) ])
    end
end
