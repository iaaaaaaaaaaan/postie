# The requests of the page on which a person works on a connection. Each brings the fields of that page.
module DraftTestHelper
  private
    def save_connection(connection, user: users(:one), texts: {}, **changes)
      draft = draft_with(Draft.of_connection(connection.reload, user), **changes)

      patch connection_path(connection), params: { draft: { **fields_of(draft), texts: } }
    end

    def create_connection(source:, destination:, user: users(:one), **changes)
      draft = draft_with(projects(:main).drafts.of_new_connection(user, source:, destination:), **changes)

      post connections_path, params: { draft: fields_of(draft) }
    end

    def draft_with(draft, destination: draft.destination, **changes)
      draft.assign_attributes(destination:, kind: destination.kind, **changes)
      draft.save! if draft.changed? && changes.any?
      draft
    end

    def fields_of(draft)
      {
        source_id: draft.source_id,
        destination_id: draft.destination_id,
        sender: draft.sender,
        began_from: draft.began_from
      }
    end
end
