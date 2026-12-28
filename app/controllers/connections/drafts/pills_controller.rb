class Connections::Drafts::PillsController < ApplicationController
  include DraftScoped

  before_action :draft

  # What a person can make of a pill.
  def show
    @pill = MessageText::Pill.read(params[:part])
    @menu = MessageText::PillMenu.new(
      @pill,
      destination: draft.flow.destination,
      sample: preview.sample_of(params[:step]),
      events: examples.events,
      place: params[:place],
      list: params[:list]
    )
  end
end
