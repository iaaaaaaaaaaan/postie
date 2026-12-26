# How far a new postie is on its way to a first message. It is read from what postie has and kept nowhere, so a postie
# that has sent a message is past it, and one without a source starts again. A message goes with its event, so a source
# that is older than any event can have sent one, and then the first run is over too.
class FirstRun
  # How long the first message is news.
  NEWS = 1.hour

  # What is still missing: a :source, its first :event, a :place for that event, or the :message itself. The first message
  # is :done for a while, and then the first run is :over.
  attr_reader :step

  # The first message that its destination took, or else the newest delivery. One that the flow left out counts only while no
  # event is there that the connection would send. Without a delivery, no event has come since there is a connection.
  attr_reader :delivery
  attr_reader :connection

  # What the next step is about: the event of the delivery, or else the newest one that can go out.
  attr_reader :event

  # Reads the step together with all that its scene speaks of. What is deleted meanwhile takes along what belongs to it, and then
  # another step can be true, so all is read again. Not from the query cache of the request, which would say the same each time.
  def initialize
    ActiveRecord::Base.uncached { @step = read until step }
  end

  def over?
    step == :over
  end

  # A message that its destination did not take, so a person has to change the connection or the destination.
  def stuck?
    step == :message && delivery.present? && delivery.state.in?(%i[ failed retrying skipped ])
  end

  # Whether new events go on, for the connection of the first one may be about to be deleted.
  def goes_on?
    connections.exists?(connection.id)
  end

  private
    # The step, or nil when something that it is about went meanwhile.
    def read
      return :over if Delivery.delivered.exists?(delivered_at: [ nil, (...NEWS.ago) ]) || sources.exists?(created_at: ...Event::KEPT_FOR.ago)

      own = deliveries.where(connection: connections).order(:id)
      find_ends deliveries.delivered.order(:delivered_at, :id).first || own.where.not(status: :skipped).last
      skipped = own.last unless delivery || event
      find_ends skipped if skipped
      return if torn?

      if delivery&.delivered? then :done
      elsif event then connection ? :message : :place
      elsif sources.none? then :source
      elsif connection && events.exists? then :message
      else :event
      end
    end

    def find_ends(delivery)
      @delivery = delivery
      @connection = delivery ? delivery.connection : connections.includes(:source, :destination).order(:id).last
      @event = find_event
    end

    # After all else of a delivery, since that goes with its event.
    def find_event
      if delivery then Event.described.includes(:source).find_by(id: delivery.event_id)
      elsif connection then events.find_by(id: connection.newest_to_send)
      else events.first
      end
    end

    def torn?
      (connection && !connection.ends?) || (event && !event.source) || (delivery && !(connection && event))
    end

    def deliveries = Delivery.includes(:last_attempt, :destination, connection: %i[ source destination ])

    # What is about to be deleted is gone already for the first run: nothing should count on it.
    def sources = Source.staying
    def connections = Connection.staying
    def events = Event.described.includes(:source).where(source: sources).newest_first
end
