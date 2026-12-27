class Connections::DraftsController < ApplicationController
  include DraftScoped

  def update
    take_over_page
    keep_and_draw
  end

  # What postie sends now is there again, or the first message of a new connection.
  def destroy
    draft.destroy if draft.persisted?
    @draft = nil
    draft.event_id = draft_fields["event_id"]
    draw focus: "draft-flow"
  end
end
