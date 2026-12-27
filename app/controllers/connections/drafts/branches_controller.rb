class Connections::Drafts::BranchesController < ApplicationController
  include DraftScoped

  MOST = 100

  # What is under a field of the event, where there is too much to come with the page.
  def show
    @value = Event::Fields.new(event).at(params[:path])
  end
end
