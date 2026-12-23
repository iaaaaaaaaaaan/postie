# How far a new postie is on its way to a first message. It is read from what postie has and kept nowhere, so a postie
# that has sent a message is past it, and one without a source starts again. A message goes with its event, so a source
# that is older than any event can have sent one, and then the first run is over too.
class FirstRun
  # How long the first message is news.
  NEWS = 1.hour

  # What is still missing: a :source, its first :event, a :place for that event, or the :message itself. The first message
  # is :done for a while, and then the first run is :over.
  def step
    @step ||=
      if Delivery.delivered.exists?(delivered_at: [ nil, (...NEWS.ago) ]) || sources.exists?(created_at: ...Event::KEPT_FOR.ago) then :over
      elsif message then :done
      elsif sources.none? then :source
      elsif connection.nil? then newest_id ? :place : :event
      elsif events.none? then :event
      else :message
      end
  end

  def over?
    step == :over
  end

  # The first message that its destination took.
  def message
    return @message if defined?(@message)

    @message = Delivery.delivered.order(:delivered_at).first
  end

  # The newest delivery, taken or not. Without one, no event has come since there is a connection.
  def delivery
    return @delivery if defined?(@delivery)

    @delivery = Delivery.where(connection: connections).order(:id).last
  end

  # A message that its destination did not take, so a person has to change the connection or the destination.
  def stuck?
    step == :message && delivery.present? && delivery.state.in?(%i[ failed retrying skipped ])
  end

  def connection
    return @connection if defined?(@connection)

    @connection = (message || delivery)&.connection || connections.order(:id).last
  end

  # What the next step is about: the event of the delivery, or else the newest one that can go out.
  def event
    @event ||=
      if sent = message || delivery
        Event.described.find(sent.event_id)
      elsif connection
        events.described.newest_first.find_by(source_id: connection.source_id)
      else
        Event.described.find_by(id: newest_id)
      end
  end

  # Whether new events go on to where the first one went, which may be about to be deleted.
  def goes_on?
    connections.exists?(connection.id)
  end

  private
    # What is about to be deleted is gone already for the first run: nothing should count on it.
    def sources = Source.staying
    def connections = Connection.staying

    def events
      Event.where(source: sources)
    end

    # Read once, so that the step and its page speak of one event.
    def newest_id
      return @newest_id if defined?(@newest_id)

      @newest_id = events.newest_first.pick(:id)
    end
end
