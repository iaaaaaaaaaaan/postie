# What a flow does with the recent events, and all about the one that a person looks at.
class Flow::Preview
  attr_reader :flow, :events, :fault

  def initialize(flow, events, event_id: nil)
    @flow = flow
    @events = events
    @event_id = event_id
  end

  # The event that a person chose, or the newest that goes through.
  def event
    @event ||= events.find { |event| event.id == (selected["id"] || @event_id) } || events.first
  end

  def status
    selected["status"] || ("error" if fault)
  end

  # Why the event goes no further.
  def message
    selected["message"] || fault
  end

  def payload
    selected["payload"]
  end

  # The message as a person reads it: texts, links, times and mentions.
  def pieces
    selected["pieces"]
  end

  # That the end of the message is missing, and why.
  def cut
    selected["cut"]
  end

  # The id of the step or the case where the run of the event ended, or nil at the end of the steps.
  def stopped_at
    selected.dig("stop", "step")
  end

  # { "left" => the value in the event, "ok" => whether it matches, "checked" => whether the run got here }
  def rule(owner_id, index)
    selected.dig("rules", "#{owner_id}.r#{index}") || {}
  end

  def reached?(id)
    outcome_of(event)["reached"].include?(id)
  end

  def passed?(event, id)
    outcome_of(event)["passed"].include?(id)
  end

  # Whether a Route sent an event to this case, or to its "otherwise".
  def took?(route_id, case_id, event = self.event)
    outcome_of(event)["cases"][route_id] == case_id
  end

  def status_of(event)
    outcome_of(event)["status"]
  end

  # The event whose values the pills of a Send show, which is another one when the chosen event does not get there.
  def sample_of(step_id)
    events.find { |event| event.id == answer["samples"][step_id] } || event
  end

  def value_of(pill, step_id, list: nil)
    values[key_of(pill, step_id, list)]
  end

  # What the recent events have where a rule looks.
  def seen_at(rule)
    answer["seen"][@flow.rules.index { |one| one.equal?(rule.hash) }] || []
  end

  def sends_any?
    events.any? { |event| status_of(event) == "send" }
  end

  private
    def outcome_of(event)
      answer["outcomes"].fetch(event&.id.to_s, NOTHING)
    end

    NOTHING = { "status" => nil, "reached" => [], "passed" => [], "cases" => {} }
    NO_ANSWER = { "outcomes" => {}, "selected" => nil, "samples" => {}, "fields" => [], "seen" => [] }

    def selected
      answer["selected"] || {}
    end

    def answer
      @answer ||= run
    end

    def run
      Transform.preview(
        @flow.to_transform,
        @flow.kind,
        @events.map(&:envelope_json),
        selected_id: @event_id,
        fields:,
        rules: @flow.rules.pluck("value")
      )
    rescue Transform::Fault => fault
      @fault = fault.message
      NO_ANSWER
    end

    def fields
      @fields ||= @flow.sends.flat_map do |step|
        @flow.text_of(step).pills.reject(&:mention?).flat_map { |pill| fields_of(pill, step["id"]) }
      end
    end

    # A pill of a list shows the list, and the pills in its text show the first item.
    def fields_of(pill, step)
      inner = pill.list? ? pill.text.pills.reject(&:mention?) : []
      [ { step:, value: pill.value }, *inner.map { |one| { step:, value: one.value, list: pill.path } } ]
    end

    def values
      @values ||= fields.map { |field| field.values_at(:step, :value, :list) }.zip(answer["fields"]).to_h
    end

    def key_of(pill, step_id, list)
      [ step_id, pill.value, list ]
    end
end
