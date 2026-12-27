class Connections::Drafts::ReturnsController < ApplicationController
  include DraftScoped

  before_action :take_over_page

  # To the message from before a version took its place.
  def create
    draft.use_kept if draft.kept?
    keep_and_draw focus: "draft-flow"
  end
end
