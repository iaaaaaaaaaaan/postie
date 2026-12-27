class Connections::Drafts::StepsController < ApplicationController
  include DraftScoped

  before_action :take_over_page

  def create
    draft.change_flow { |flow| @added = flow.add_step(params[:type], place: params[:place], before: params[:before]) }
    keep_and_draw
  end

  def destroy
    draft.change_flow { |flow| flow.remove_step(params[:id]) }
    keep_and_draw focus: params[:focus]
  end
end
