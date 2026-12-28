# What is in no project: who came to postie or went, and what became of its projects.
class Owner::ChangesController < ApplicationController
  include OwnerOnly

  def index
    changes = Change.where(project: nil).includes(:subject).newest_first
    changes = changes.where(id: ...params[:before].to_s.to_i) if params[:before]

    @changes = changes.limit(Change::PAGE).to_a
    @older = changes.offset(Change::PAGE).exists?
  end
end
