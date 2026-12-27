# A page on which a person works on their draft of a connection, or of a new one. A request that changes the draft
# brings all fields of the page, so nothing that they typed is lost, and its answer draws the page around what they work
# in.
module DraftScoped
  extend ActiveSupport::Concern

  NEW = "new" # in the place of the id of a connection

  included do
    helper DraftsHelper, FlowsHelper, PillsHelper
    rescue_from ActiveRecord::RecordNotFound, with: :tell_deletion
    rescue_from MessageText::Unknown, JSON::ParserError, with: -> { head :unprocessable_content }
    helper_method :connection_id, :draft, :draft_fields, :sources, :destinations
    helper_method :examples, :newest_id, :preview, :event
  end

  private
    def draft
      @draft ||= find_draft.tap { |draft| draft.event_id = params[:event_id] if params[:event_id] }
    end

    # As it stands on the page.
    def take_over_page
      draft.write draft_fields
    end

    def keep_and_draw(**options)
      draft.keep
      @preview = nil
      draw(**options)
    end

    # The id in `focus` is of what goes on with the keyboard, where a press takes away what had it.
    def draw(focus: nil, status: :ok)
      @focus = focus
      render "connections/drafts/draw", formats: :turbo_stream, status:
    end

    def examples
      @examples ||= Draft::Examples.new(
        draft.source,
        event_id: draft.event_id,
        newest_id: draft_fields["newest_id"],
        counts: draft_fields.fetch("older", {})
      )
    end

    # The newest event when the page opened.
    def newest_id
      draft_fields["newest_id"] || Event.maximum(:id)
    end

    def preview
      @preview ||= Flow::Preview.new(draft.flow, examples.events, event_id: draft.event_id)
    end

    def event
      preview.event
    end

    # Nothing new connects to what is about to go. A connection keeps the ends that it has.
    def sources
      @sources ||= to_choose(Source, draft.connection&.source_id)
    end

    def destinations
      @destinations ||= to_choose(Destination, draft.connection&.destination_id)
    end

    def to_choose(model, connected_id)
      model.staying.or(model.where(id: connected_id)).by_name.to_a
    end

    def draft_fields
      @draft_fields ||= params.fetch(:draft, {}).permit(
        :source_id, :destination_id, :event_id, :newest_id, :tree, :kind, :sender, :began_from,
        matches: {}, labels: {}, rules: {}, texts: {}, lists: {}, older: {}
      ).to_h
    end

    # A page that is still open keeps what a person wrote, and says why postie does not.
    def tell_deletion(missing)
      is_gone = connection_id != NEW && !Connection.working.exists?(connection_id)
      raise missing unless is_gone && request.format.turbo_stream?

      render "connections/drafts/deleted", formats: :turbo_stream, status: :not_found
    end

    def find_draft
      if connection_id == NEW
        draft_of_new_connection
      else
        # In one query, so that a connection whose source or destination is being deleted comes whole or not at all.
        Draft.of_connection(Connection.working.eager_load(:source, :destination).find(connection_id), Current.user)
      end
    end

    def connection_id
      params[:connection_id]
    end

    # A person can come back to their draft from another source. The draft takes that with the first change, and until
    # then the page says so in its links.
    def draft_of_new_connection
      draft = Draft.of_new_connection(Current.user, source: first_source, destination: first_destination)
      draft.join(source: named(Source), destination: named(Destination)) if request.get? || request.head?
      draft
    end

    def first_source
      named(Source) || heard_last || Source.staying.by_name.first
    end

    def first_destination
      named(Destination) || Destination.staying.by_name.first
    end

    def heard_last
      Source.staying.find_by(id: Event.newest_first.pick(:source_id))
    end

    def named(model)
      model.staying.find_by(id: params["#{model.name.downcase}_id"])
    end
end
