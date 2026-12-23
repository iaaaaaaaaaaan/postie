class WatchesController < ApplicationController
  include DeletionKnown, WatchParams

  before_action -> { @watch = Watch.find(params[:id]) }, only: %i[ edit update ]

  def new
    @watch = Watch.for_new_source
  end

  def create
    @watch = Watch.for_new_source(watch_params)

    if @watch.save
      Watch.look_at(@watch.id)
      redirect_to (FirstRun.new.step == :event ? root_path : @watch.source), notice: "Created #{@watch.name}.", about: helpers.dom_id(@watch.source)
    else
      render :new, status: :unprocessable_content
    end
  end

  def edit
  end

  def update
    if @watch.change(watch_params)
      Watch.due.look_at(@watch.id)
      redirect_to (FirstRun.new.step == :event ? root_path : @watch.source), status: :see_other, notice: "Saved #{@watch.name}.", about: helpers.dom_id(@watch.source, :change)
    else
      render :edit, status: :unprocessable_content
    end
  end

  private
    # The log has a watch under its source.
    def place_in_log = "source:#{Change.at(super).pick(:subject_id)}"
end
