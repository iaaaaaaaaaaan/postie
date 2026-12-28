# What a person makes of a connection until they save it, or of a new one. Each person has a draft of their own, and a
# row is there only once it differs from what postie does.
class Draft < ApplicationRecord
  belongs_to :project
  belongs_to :user
  belongs_to :connection, optional: true
  belongs_to :source, -> { staying }, optional: true
  belongs_to :destination, -> { staying }, optional: true
  belongs_to :event, optional: true # the one that the person looks at

  def self.of_connection(connection, user)
    find_or_initialize_by(user:, connection:) do |draft|
      draft.assign_attributes(
        project: connection.project,
        source: connection.source,
        destination: connection.destination,
        kind: connection.destination.kind,
        transform: connection.transform,
        began_from: connection.setup_digest
      )
    end
  end

  def self.of_new_connection(user, source:, destination:)
    find_or_initialize_by(user:, connection: nil) do |draft|
      draft.assign_attributes source:, destination:, kind: destination&.kind || Destination::Slack.kind
    end
  end

  # The message of a new connection is postie's own until a person changes it.
  def flow
    @flow ||= Flow.new(transform || first_transform(sender), kind)
  end

  # What sends to the source, by its newest event. The first message fits it.
  def sender
    @sender ||= sender_of(Event.where(source:).no_larger_than(Examples::LARGEST).newest_first.first).key
  end

  # Takes over what stands on the page. The page says what it was made from, since that can be something else by now.
  def write(fields)
    self.began_from = fields["began_from"]
    look_at fields["event_id"]
    move_to fields["kind"] if fields["kind"].present? && fields["kind"] != kind
    @flow = Flow.new(transform || first_transform(fields["sender"]), kind)
    Flow::Edits.new(flow, fields, source:).write
    keep_flow unless transform.nil? && flow == Flow.new(first_transform(fields["sender"]), kind)
    move fields
  end

  # With which event the person tries the message.
  def look_at(event_id)
    self.event_id = project.events.where(id: event_id).pick(:id)
  end

  def keep
    if same_as_connection?
      destroy if persisted?
    else
      save!
    end
  end

  def change_flow
    yield flow
    keep_flow
  end

  # Of the message for another kind of destination, what this kind takes. What a person had here before is one step
  # back.
  def use_version(version)
    replaced = flow
    conversion = conversion_of(version)
    @left_out = conversion.lost
    replace_flow conversion.flow
    self.kept = kept.merge(kind => replaced.to_transform) if versions_like(replaced).empty?
  end

  # The two take turns, so a second press leads back.
  def use_kept
    replaced = flow
    replace_flow kept_flow(kind)
    self.kept = kept.merge(kind => replaced.to_transform)
  end

  def kept?
    kept.key?(kind)
  end

  # The versions that say what this flow says.
  def versions_like(flow = self.flow)
    connection ? connection.versions.select { |version| conversion_of(version).flow == flow } : []
  end

  # The mentions that the message had to leave out just now, since this kind of destination does not have them.
  def left_out
    @left_out || []
  end

  # For somebody who comes from one end of the connection to be.
  def join(source: nil, destination: nil)
    move({ "source_id" => source&.id, "destination_id" => destination&.id }.compact)
  end

  # Whether somebody saved the connection after this draft began.
  def outdated?
    connection.present? && began_from != connection.setup_digest
  end

  # The connection as a save makes it.
  def result
    result = connection ? Connection.find(connection.id) : project.connections.new
    result.assign_attributes(source:, destination:, transform: flow.finished.to_transform)
    result
  end

  private
    def sender_of(event)
      return Source::Kind::GENERIC unless event

      Source::Kind.of(Webhook.new(headers: event.headers, body: event.body))
    end

    def first_transform(sender)
      Transform.starter(kind, sender)
    end

    def keep_flow
      self.transform = flow.to_transform
    end

    def replace_flow(flow)
      @flow = flow
      keep_flow
    end

    def conversion_of(version)
      Flow::Conversion.new(Flow.new(version.transform, version.kind), kind)
    end

    def move(fields)
      self.source = project.sources.staying.find_by(id: fields["source_id"]) if fields.key?("source_id")
      if fields.key?("destination_id")
        self.destination = project.destinations.staying.find_by(id: fields["destination_id"])
      end
      @sender = nil
      @flow = nil
      move_to destination.kind if destination && destination.kind != kind
    end

    # What a person made for a kind of destination is there again when they come back to it.
    def move_to(other_kind)
      return self.kind = other_kind if transform.nil?

      conversion = Flow::Conversion.new(flow, other_kind)
      made_before = kept_flow(other_kind)
      @left_out = conversion.lost unless made_before
      self.kept = kept_after_move(made_before, other_kind)
      self.kind = other_kind
      replace_flow made_before || conversion.flow
    end

    # Not a flow that is only the other one for this kind.
    def kept_after_move(made_before, other_kind)
      rest = kept.except(other_kind)
      if made_before && Flow::Conversion.new(made_before, kind).flow == flow
        rest.except(kind)
      else
        rest.merge(kind => flow.to_transform)
      end
    end

    def kept_flow(kind)
      Flow.new(kept[kind], kind) if kept.key?(kind)
    end

    def same_as_connection?
      connection.present? && kept.empty? && source == connection.source && destination == connection.destination &&
        flow == Flow.new(connection.transform, connection.destination.kind)
    end
end
