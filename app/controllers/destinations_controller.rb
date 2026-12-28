class DestinationsController < ApplicationController
  before_action :set_destination, only: %i[ edit update destroy ]

  def index
    @destinations = Current.project.destinations.staying.by_name
  end

  def new
    @destination = new_destination(name: (kind.title if Current.project.destinations.staying.none?))
    # Also for the frame, whose page has another URL. Turbo learns that URL only from a page with the same head.
    render layout: "application"
  end

  def create
    @destination = new_destination(destination_params(kind))

    if made = @destination.save_once
      redirect_to after_create(made), notice: "Created #{made.name}."
    else
      render :new, status: :unprocessable_content
    end
  end

  def edit
  end

  def update
    if @destination.update(destination_params(@destination.class))
      shown_on_wire = FirstRun.new.stuck? || repairing?(@destination)

      redirect_to shown_on_wire ? wire_path : destinations_path, status: :see_other,
        notice: "Updated #{@destination.name}.", about: helpers.dom_id(@destination, :change)
    else
      render :edit, status: :unprocessable_content
    end
  end

  def destroy
    @destination.delete_later
    redirect_to destinations_path, status: :see_other, undo: @destination.last_change.id,
      notice: "Deleted #{@destination.name}."
  end

  private
    def set_destination
      @destination = Current.project.destinations.staying.find(params[:id])
    end

    # A signed destination shows its secret first. While nothing is connected, the way goes on to what is still missing.
    def after_create(destination)
      if destination.signed? then edit_destination_path(destination)
      elsif FirstRun.new.step.in?(%i[ source event ]) then wire_path
      elsif connection_comes_next? then new_connection_path(destination_id: destination)
      else destinations_path
      end
    end

    def connection_comes_next?
      Current.project.sources.staying.exists? && Current.project.connections.staying.none?
    end

    def new_destination(attributes)
      kind.new(project: Current.project, **attributes)
    end

    def kind
      params[:kind] ? Destination.find_kind(params[:kind]) : Destination.kinds.first
    end

    def destination_params(kind)
      params.expect(destination: [ :name, *kind.fields.map(&:name) ])
    end
end
