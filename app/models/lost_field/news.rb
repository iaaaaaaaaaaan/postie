# What an alert says of fields that the message of one connection misses. A time and the name of a field are parts of
# their own in a sentence, see Alert, because a chat and a mail show them in their own way.
class LostField::News
  def initialize(fields)
    @fields = fields
    @connection = fields.first.connection
  end

  def when_new
    outcomes = LostField.outcomes(@fields).fetch(@connection.id, [])

    {
      title: helpers.missing_fields(Wire::LostFields.new(@connection, @fields)),
      sentences: [ [ *came_without, what_becomes_of_messages(outcomes.map(&:first)) ].compact ],
      link_text: "Open the message",
      url: page_of_message(outcomes.map(&:last).max)
    }
  end

  def when_back
    {
      good: true,
      title: "#{@connection.source.name} sends the #{"field".pluralize(@fields.size)} again",
      sentences: [ [ "#{kinds_of(@fields)} have ", *names_of(@fields), " again." ] ]
    }
  end

  # The message does without them now, somebody closed them, or the connection is gone or has another source.
  def when_not_expected
    source = @connection.source.name

    {
      good: true,
      title: "Nothing is left to do for #{@connection.name}",
      sentences: [ [ "postie no longer expects ", *names_of(@fields), " in #{kinds_of(@fields)} of #{source}." ] ]
    }
  end

  private
    # A sentence for all that left the same events at the same time.
    def came_without
      together = @fields.group_by { |field| [ field.since, field.topics.sort_by(&:to_s) ] }

      together.flat_map do |(since, _), fields|
        [ "Since ", { "time" => since.iso8601 }, ", #{kinds_of(fields)} have come without ", *names_of(fields), ". " ]
      end
    end

    def what_becomes_of_messages(statuses)
      name = @connection.destination.name
      them = @fields.one? ? "it" : "them"

      if statuses.include?("delivered")
        "Messages to #{name} go out without #{them}."
      elsif statuses.include?("failed")
        "Messages to #{name} fail without #{them}."
      elsif statuses.include?("skipped")
        "Nothing goes to #{name} for these events."
      end
    end

    # As in "push and star events".
    def kinds_of(fields)
      helpers.kinds_of_events(fields.flat_map(&:topics).uniq)
    end

    # As in "amount, currency, and total", with each name as a part.
    def names_of(fields)
      names = fields.map { |field| { "code" => helpers.short_path(field.path) } }
      *others, last = names
      return names if others.empty?

      commas = others.flat_map { |name| [ name, ", " ] }
      commas[-1] = others.one? ? " and " : ", and "
      [ *commas, last ]
    end

    def page_of_message(event_id)
      Rails.application.routes.url_helpers.edit_connection_url(@connection.project, @connection, event_id:)
    end

    def helpers
      ApplicationController.helpers
    end
end
