# What the wire and the page of an event read. A body can have 25 MiB, and so can what came instead of it, so neither
# loads what it cannot show.
module Event::Wired
  extend ActiveSupport::Concern

  DESCRIBED = 64.kilobytes
  SHOWN = 128.kilobytes
  RAW_SHOWN = 10_000 # characters

  included do
    after_create_commit -> { OpenPages.refresh { project } }
    after_update_commit -> { OpenPages.refresh { [ project, self ] } }

    scope :described, -> { without_body("CASE WHEN octet_length(events.body) <= #{DESCRIBED} THEN events.body END AS described_body") }
    scope :shown, -> do
      without_body "octet_length(events.body) AS body_size", "substr(events.raw_body, 1, #{RAW_SHOWN + 1}) AS raw_start",
        "CASE WHEN octet_length(events.body) <= #{SHOWN} THEN events.body ELSE substr(events.body, 1, #{SHOWN}) END AS shown_body"
    end
    # The size is that of the body as it came.
    scope :without_body, ->(*columns) { select(column_names - %w[ body raw_body ], "octet_length(coalesce(events.raw_body, events.body)) AS size", *columns) }
  end

  def summary
    @summary ||= begin
      body = has_attribute?(:described_body) ? described_body : (shown_body if body_size <= DESCRIBED)
      Event::Summary.new(name, (sender.news_in(body) if body))
    end
  end

  # SQLite cuts after so many characters, and these can have 4 bytes each.
  def shown_start
    shown_body.byteslice(0, SHOWN).scrub("")
  end

  def shown_whole?
    body_size <= SHOWN
  end

  def came_as_json?
    read_as == "json"
  end

  def raw_shown
    raw_start.first(RAW_SHOWN)
  end

  def raw_shown_whole?
    raw_start.size <= RAW_SHOWN
  end

  # Oldest first.
  def ordered_deliveries
    deliveries.select { it.connection&.staying? }.sort_by(&:id)
  end

  # In the order of its page, which names both ends of a connection. What failed at some time comes first, also after it
  # arrived, so that no row moves when a person presses in it. What went out a second time follows the first.
  def deliveries_by_need
    firsts = {}
    chains = ordered_deliveries.group_by do |delivery|
      firsts[delivery.id] = firsts[delivery.resend_of_id] || delivery.id
    end

    chains.values.partition { |chain| chain.any?(&:cause_id?) }.flatten
  end

  # One for each connection: of those that went out again, the last.
  def current_deliveries
    resent = deliveries.filter_map(&:resend_of_id).to_set

    ordered_deliveries.reject { resent.include?(it.id) }
  end

  def deliveries_to_decide
    current_deliveries.reject(&:pending?)
  end

  def first_failure_to_end
    deliveries_to_decide.find { |delivery| delivery.failed? && delivery.first_press }
  end

  # Why no delivery of it is there, as the name of a state. Deliveries go with their connection.
  def undelivered_state
    if sent_at?
      :connection_deleted
    elsif repeat?
      :repeat
    elsif source.staying_connections.any?
      :before_connection
    else
      :not_connected
    end
  end

  def settled?
    ordered_deliveries.any? && ordered_deliveries.none?(&:pending?)
  end

  # The worst thing that happened to it, or nil when no connection took it.
  def state
    Delivery::STATES.find { |state| current_deliveries.any? { it.state == state } }
  end

  def state_on_wire
    state || undelivered_state
  end
end
