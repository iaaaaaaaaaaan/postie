class Connections::Drafts::VersionsController < ApplicationController
  include DraftScoped

  before_action :take_over_page

  def update
    draft.use_version draft.connection.versions.find(params[:id])
    keep_and_draw focus: "draft-flow"
  end
end
