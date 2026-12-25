class SourcesController < ApplicationController
  include DeletionKnown

  LATEST = 5 # events, on the page of their source

  before_action :set_source, only: %i[ show edit update destroy ]

  def index
    @sources = Source.includes(:watch).order(:name)
    @deletions = Change.deletions_of(@sources)
  end

  def show
    @events = Wire.newest_of(@source, LATEST)
    return render "watches/show" if @source.watch

    @refusal = Wire::Refusal.of(@source)
    @url_checks = @source.url_checks.newest_first.limit(5).to_a
  end

  def new
    @source = Source.new(name: (Source::FIRST_NAME if Source.none?))
  end

  def create
    @source = Source.new(source_params)

    if @source.save
      redirect_to (FirstRun.new.step == :event ? root_path : @source), notice: "Created #{@source.name}.", about: helpers.dom_id(@source)
    else
      render :new, status: :unprocessable_content
    end
  end

  def edit
    redirect_to edit_watch_path(@source.watch) if @source.watch
  end

  def update
    if @source.update(source_params)
      redirect_to @source, status: :see_other, notice: "Saved #{@source.name}.", about: helpers.dom_id(@source, :change)
    else
      render :edit, status: :unprocessable_content
    end
  end

  def destroy
    deletion = @source.delete_later
    redirect_to sources_path, status: :see_other, notice: "Deleting #{@source.name}.", about: nil, undo: deletion.id
  end

  private
    def set_source
      @source = Source.find(params[:id])
    end

    def source_params
      params.expect(source: [ :name, :kind ])
    end
end
