class Connections::Drafts::MentionsController < ApplicationController
  include DraftScoped

  # A pill for the ID of a person or a group, or what is wrong with it.
  def show
    @mentions = draft.flow.destination.mentions
    @id = params[:id].to_s.strip
  end
end
