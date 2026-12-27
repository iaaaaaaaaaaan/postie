class Connections::Drafts::FieldsController < ApplicationController
  include DraftScoped

  # The fields of the event, for a rule, for a message, or for the text for each item of a list.
  def index
    fields = Event::Fields.new(event) if event
    @fields = params[:list] ? fields&.of_items(params[:list]) : fields&.all
  end
end
