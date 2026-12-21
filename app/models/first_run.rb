# How far a new postie is on its way to a first message. It is read from what postie has and kept nowhere, so a postie
# that has sent a message is past it, and one without a source starts again.
class FirstRun
  # How long the first message is news.
  NEWS = 1.hour

  # What is still missing: a :source, its first :event, a :place for that event, or the :message itself. The first message
  # is :done for a while, and then the first run is :over.
  def step
    @step ||=
      if Delivery.delivered.exists?(delivered_at: [ nil, (...NEWS.ago) ]) then :over
      elsif message then :done
      elsif Source.none? then :source
      elsif Event.none? then :event
      elsif Connection.none? then :place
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

    @delivery = Delivery.order(:id).last
  end

  # A message that its destination did not take, so a person has to change the connection or the destination.
  def stuck?
    step == :message && delivery.present? && delivery.state.in?(%i[ failed retrying skipped ])
  end

  def connection
    (message || delivery)&.connection || Connection.order(:id).last
  end

  # What the next step is about: the event of the delivery, or else the newest one that can go out.
  def event
    @event ||= begin
      events = Event.described.newest_first

      if sent = message || delivery
        events.find(sent.event_id)
      elsif connection
        events.find_by(source_id: connection.source_id)
      else
        events.first
      end
    end
  end
end
