# The fields whose values make good cases of a Route, from the recent events: those that the kind of the source
# suggests, and those that have a few different values.
class Flow::CaseFields
  DEEPEST = 4
  FEW = 12
  SUGGESTED = {
    "github" => [ "event.kind", "headers.x-github-event", "body.action" ],
    "sns" => [ "event.kind", "body.Message.AlarmName", "body.Message.Region", "body.Subject", "body.TopicArn" ],
    "generic" => [ "event.kind" ]
  }

  def initialize(sender, events)
    @sender = sender
    @events = events
  end

  def suggested
    @suggested ||= SUGGESTED.fetch(@sender).select { |path| values_at(path).many? }
  end

  def others
    varying = values.keys.select { |path| values_at(path).size.between?(2, FEW) }
    (varying - suggested).sort_by { |path| [ values_at(path).size, path ] }
  end

  # For a list to choose from.
  def groups
    groups = { "Suggested" => suggested, "Fields that vary in your events" => others }.compact_blank
    groups.transform_values { |paths| paths.map { |path| [ Event::Fields.short(path), path ] } }
  end

  # As texts, since a case compares them so.
  def values_at(path)
    values.fetch(path, [])
  end

  private
    def values
      @values ||= fields.group_by(&:path).transform_values do |found|
        found.map { |field| text_of(field.value) }.uniq
      end
    end

    def fields
      @events.flat_map do |event|
        Event::Fields.new(event).all.select { |field| one_value?(field.value) && near?(field.path) && !our_own?(field.path) }
      end
    end

    def one_value?(value)
      !value.is_a?(Hash) && !value.is_a?(Array)
    end

    def near?(path)
      path.count(".") < DEEPEST
    end

    # What postie says of an event is another text each time, but for its kind.
    def our_own?(path)
      path.start_with?("event.", "source.") && path != "event.kind"
    end

    def text_of(value)
      value.nil? ? "" : value.to_s
    end
end
