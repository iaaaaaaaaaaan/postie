class DestinationsController < ApplicationController
  before_action :set_destination, only: %i[ edit update destroy ]

  def index
    @destinations = Destination.order(:name)
    @waiting = Subscription.waiting.where.not(id: Subscription.ended).joins(:connection).group(:destination_id).count
  end

  def new
    @destination = kind.new
  end

  def create
    @destination = kind.new(destination_params(kind))

    if @destination.save
      has_a_secret_to_give = @destination.signed? || @destination.new_access_token
      redirect_to has_a_secret_to_give ? edit_destination_path(@destination) : destinations_path,
        notice: "Created #{@destination.name}.", flash: { access_token: @destination.new_access_token }.compact
    else
      render :new, status: :unprocessable_content
    end
  end

  def edit
    # Or the back button of the browser would show the token a second time.
    no_store if flash[:access_token]
  end

  def update
    if @destination.update(destination_params(@destination.class))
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

    def kind
      params[:kind] ? Destination.find_kind(params[:kind]) : Destination.kinds.first
    end

    def destination_params(kind)
      params.expect(destination: [ :name, *kind.fields.map(&:name) ])
    end
end
