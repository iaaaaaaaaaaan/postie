module EventsHelper
  def received_at(event)
    time_tag event.created_at, event.created_at.to_fs(:db)
  end

  # JSON::Fragment keeps a number as it was sent, such as 10.00.
  def pretty_payload(event)
    JSON.pretty_generate(event.payload(decimal_class: JSON::Fragment))
  rescue JSON::NestingError
    event.body
  end
end
