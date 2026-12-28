class SourcesController < ApplicationController
  LATEST = 5 # events, on the page of their source

  before_action :set_source, only: %i[ show edit update destroy ]

  def index
    @sources = Current.project.sources.staying.by_name
  end

  def show
    @events = Wire.newest_of(@source, LATEST)
    @refusal = Wire::Refusal.of(@source)
    @url_checks = @source.url_checks.newest_first.limit(5).to_a
  end

  def new
    sources = Current.project.sources
    @source = sources.new(name: (Source::FIRST_NAME if sources.staying.none?))
  end

  def create
    @source = Current.project.sources.new(source_params)

    if @source.save
      redirect_to FirstRun.new(Current.project).step == :event ? wire_path : @source,
        notice: "Created #{@source.name}.", about: helpers.dom_id(@source)
    else
      render :new, status: :unprocessable_content
    end
  end

  def edit
  end

  def update
    if @source.change_setup(source_params)
      # The page has the name as its title, and does not say the kind.
      redirect_to @source, status: :see_other, notice: [ "Saved #{@source.name}.", helpers.check_gone(@source) ].compact.join(" "),
        about: (helpers.dom_id(@source) unless @source.saved_change_to_kind?)
    else
      render :edit, status: :unprocessable_content
    end
  end

  def destroy
    @source.delete_later
    redirect_to sources_path, status: :see_other, undo: @source.last_change.id,
      notice: "Deleted #{@source.name}."
  end

  private
    def set_source
      @source = Current.project.sources.staying.find(params[:id])
    end

    def source_params
      params.expect(source: [ :name, :kind ])
    end
end
