class DestinationsController < ApplicationController
  before_action :set_destination, only: %i[ edit update destroy ]

  def index
    @destinations = Destination.order(:name)
  end

  def new
    @destination = Destination::Slack.new
  end

  def create
    @destination = Destination::Slack.new(destination_params)

    if @destination.save
      redirect_to destinations_path, notice: "Created #{@destination.name}."
    else
      render :new, status: :unprocessable_content
    end
  end

  def edit
  end

  def update
    if @destination.update(destination_params)
      redirect_to destinations_path, status: :see_other, notice: "Updated #{@destination.name}."
    else
      render :edit, status: :unprocessable_content
    end
  end

  def destroy
    @destination.destroy!
    redirect_to destinations_path, status: :see_other, notice: "Deleted #{@destination.name}."
  end

  private
    def set_destination
      @destination = Destination.find(params[:id])
    end

    def destination_params
      params.expect(destination: [ :name, :webhook_url ])
    end
end
