# What the wire and the page of an event read. A body can have 10 MiB, so neither loads one that it cannot show.
module Event::Wired
  extend ActiveSupport::Concern

  DESCRIBED = 64.kilobytes
  SHOWN = 128.kilobytes

  included do
    after_create_commit -> { OpenPages.refresh(:wire) }

    scope :described, -> { without_body("CASE WHEN octet_length(events.body) <= #{DESCRIBED} THEN events.body END AS described_body") }
    scope :shown, -> { without_body("CASE WHEN octet_length(events.body) <= #{SHOWN} THEN events.body ELSE left(events.body, #{SHOWN}) END AS shown_body") }
    scope :without_body, ->(*columns) { select(:id, :source_id, :headers, :created_at, "octet_length(events.body) AS size", *columns) }
  end

  def summary
    @summary ||= Event::Summary.new(headers, has_attribute?(:described_body) ? described_body : (shown_body if size <= DESCRIBED))
  end

  # PostgreSQL cuts after so many characters, and these can have 4 bytes each.
  def shown_start
    shown_body.byteslice(0, SHOWN).scrub("")
  end

  def shown_whole?
    size <= SHOWN
  end

  # The worst thing that happened to it, or nil when no connection took it.
  def state
    Delivery::STATES.find { |state| deliveries.any? { it.state == state } }
  end
end
